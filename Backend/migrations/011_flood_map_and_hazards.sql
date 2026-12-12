CREATE TABLE flood_hazards (
  id uuid PRIMARY KEY,
  kind text NOT NULL CHECK (kind IN ('flood_zone', 'road_blocked')),
  severity text NOT NULL CHECK (severity IN ('light', 'severe', 'danger')),
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  province text NOT NULL DEFAULT '',
  latitude double precision NOT NULL CHECK (latitude >= -90 AND latitude <= 90),
  longitude double precision NOT NULL CHECK (longitude >= -180 AND longitude <= 180),
  radius_metres integer NOT NULL DEFAULT 500 CHECK (radius_metres >= 50 AND radius_metres <= 50000),
  reported_by uuid NOT NULL REFERENCES accounts(id),
  active boolean NOT NULL DEFAULT true,
  updated_by uuid REFERENCES accounts(id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  deactivated_at timestamptz
);

CREATE INDEX flood_hazards_active_idx
  ON flood_hazards(active, severity, updated_at DESC);

