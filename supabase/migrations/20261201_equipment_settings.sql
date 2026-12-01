-- What the user's gym has: enabled plates, bar weight and dumbbell step, per
-- unit (`EquipmentSettings` in the app). NULL until the user edits it; the app
-- falls back to standard plates, a 45 lb / 20 kg bar and 5 lb / 2.5 kg
-- dumbbells. Covered by the existing "update own profile" RLS policy.
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS equipment_settings JSONB;
