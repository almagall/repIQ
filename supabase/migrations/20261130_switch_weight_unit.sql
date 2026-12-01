-- Weights are stored in the user's chosen unit (profiles.weight_unit). Switching
-- unit converts every weight the user owns in one transaction, so the app can
-- keep treating stored numbers as plain numbers — the engine, PR checks and
-- charts never see a unit. A partial conversion would mix units in one
-- history, so this is all-or-nothing by construction (a single function call).
--
-- Everything is converted exactly (2 dp), including next-session targets and
-- goal targets, so a switch is reversible: lb -> kg -> lb returns the original
-- numbers. Rounding to plates happens in the app when a target is prescribed
-- (`ActiveWorkoutViewModel.perSetTarget`), not here — rounding here in both
-- directions drifted (a 2.5 kg step is 5.5 lb, so 25 lb -> 12.5 kg -> 30 lb).
-- `weight >= target` comparisons survive conversion because both sides go
-- through the same monotonic rounding.
--
-- SECURITY DEFINER because training_maxes has no UPDATE policy (it's
-- append-only for the client). Every statement is scoped to auth.uid().

CREATE OR REPLACE FUNCTION public.convert_weight_value(v NUMERIC, factor NUMERIC, to_lbs BOOLEAN)
RETURNS NUMERIC
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN v IS NULL THEN NULL
        WHEN to_lbs AND ABS(v * factor - ROUND(v * factor * 4) / 4) < 0.015
            THEN ROUND(v * factor * 4) / 4
        ELSE ROUND(v * factor, 2)
    END
$$;

CREATE OR REPLACE FUNCTION public.switch_weight_unit(new_unit TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    uid UUID := auth.uid();
    old_unit TEXT;
    factor NUMERIC;
    to_lbs BOOLEAN := new_unit = 'lbs';
BEGIN
    IF uid IS NULL THEN
        RAISE EXCEPTION 'not authenticated';
    END IF;
    IF new_unit NOT IN ('lbs', 'kg') THEN
        RAISE EXCEPTION 'invalid unit: %', new_unit;
    END IF;

    -- Row lock: two switches racing (two devices) can't both convert.
    SELECT weight_unit INTO old_unit FROM profiles WHERE id = uid FOR UPDATE;
    IF old_unit IS NULL OR old_unit = new_unit THEN
        RETURN;
    END IF;

    IF new_unit = 'kg' THEN
        factor := 0.45359237;
    ELSE
        factor := 1 / 0.45359237;
    END IF;

    UPDATE workout_sets s
    SET weight = convert_weight_value(s.weight, factor, to_lbs),
        target_weight = convert_weight_value(s.target_weight, factor, to_lbs)
    FROM workout_sessions ws
    WHERE s.session_id = ws.id AND ws.user_id = uid;

    UPDATE progression_log
    SET previous_weight = convert_weight_value(previous_weight, factor, to_lbs),
        estimated_1rm = convert_weight_value(estimated_1rm, factor, to_lbs),
        target_weight = convert_weight_value(target_weight, factor, to_lbs)
    WHERE user_id = uid;

    UPDATE training_maxes
    SET value = convert_weight_value(value, factor, to_lbs)
    WHERE user_id = uid;

    UPDATE personal_records
    SET value = convert_weight_value(value, factor, to_lbs)
    WHERE user_id = uid AND record_type IN ('weight', 'volume', 'estimated_1rm');

    -- Goals carry their own unit label ('lbs', 'lbs/week', ...); only goals
    -- measured in the old unit are touched, and the label moves with them.
    UPDATE goals
    SET target_value = convert_weight_value(target_value::NUMERIC, factor, to_lbs),
        current_value = convert_weight_value(current_value::NUMERIC, factor, to_lbs),
        starting_value = convert_weight_value(starting_value::NUMERIC, factor, to_lbs),
        unit = new_unit || SUBSTRING(unit FROM LENGTH(old_unit) + 1)
    WHERE user_id = uid AND unit LIKE old_unit || '%';

    -- Monthly recaps: the scalar columns are converted so month-over-month
    -- reads stay in one unit. The `data` deck is a rendered snapshot and keeps
    -- the unit it was generated in (it records it in data->'weightUnit';
    -- decks from before that field are pounds).
    UPDATE monthly_wrapped
    SET total_volume = total_volume * factor,
        top_exercise_volume = top_exercise_volume * factor,
        biggest_pr_value = CASE WHEN biggest_pr_type = 'reps' THEN biggest_pr_value
                                ELSE biggest_pr_value * factor END
    WHERE user_id = uid;

    UPDATE profiles SET weight_unit = new_unit WHERE id = uid;
END;
$$;

-- Supabase grants new functions to anon by default; PUBLIC alone isn't enough.
REVOKE ALL ON FUNCTION public.switch_weight_unit(TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.convert_weight_value(NUMERIC, NUMERIC, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.switch_weight_unit(TEXT) TO authenticated;
