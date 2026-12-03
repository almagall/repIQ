-- Link each progression_log row to the session whose completion produced it.
--
-- Until now a row carried only (exercise, workout day, created_at), so the
-- History tab's lift story had to infer which workout a decision came from.
-- Written by WorkoutFinalizer from this release on; older rows stay NULL and
-- the client keeps inferring for them.
--
-- Additive and nullable: clients that don't send it keep working.

ALTER TABLE public.progression_log
    ADD COLUMN IF NOT EXISTS session_id UUID
        REFERENCES public.workout_sessions(id) ON DELETE SET NULL;
