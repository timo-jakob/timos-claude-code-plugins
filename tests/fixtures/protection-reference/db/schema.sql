-- Pawprint: the one PostgreSQL database behind pawprint-api (#3272 reference product).
-- An invented product. Every practice that signs up shares this one database:
-- each row carries its practice_id, and the API filters on it.

CREATE TABLE practices (
  id            uuid PRIMARY KEY,
  name          text NOT NULL,
  city          text NOT NULL,
  plan          text NOT NULL CHECK (plan IN ('starter', 'clinic', 'group'))
);

CREATE TABLE staff (
  id             uuid PRIMARY KEY,
  practice_id    uuid NOT NULL REFERENCES practices (id),
  full_name      text NOT NULL,
  email          text NOT NULL,
  role           text NOT NULL CHECK (role IN ('vet', 'nurse', 'reception')),
  licence_number text
);

CREATE TABLE owners (
  id           uuid PRIMARY KEY,
  practice_id  uuid NOT NULL REFERENCES practices (id),
  full_name    text NOT NULL,
  email        text,
  phone        text NOT NULL,
  home_address text NOT NULL
);

CREATE TABLE pets (
  id           uuid PRIMARY KEY,
  practice_id  uuid NOT NULL REFERENCES practices (id),
  owner_id     uuid NOT NULL REFERENCES owners (id),
  name         text NOT NULL,
  species      text NOT NULL,
  born_on      date
);

CREATE TABLE medical_records (
  id           uuid PRIMARY KEY,
  practice_id  uuid NOT NULL REFERENCES practices (id),
  pet_id       uuid NOT NULL REFERENCES pets (id),
  vet_id       uuid NOT NULL REFERENCES staff (id),
  seen_on      date NOT NULL,
  diagnosis    text NOT NULL,
  prescription text,
  dosage_mg    numeric(8, 2)
);

CREATE TABLE appointments (
  id           uuid PRIMARY KEY,
  practice_id  uuid NOT NULL REFERENCES practices (id),
  pet_id       uuid NOT NULL REFERENCES pets (id),
  vet_id       uuid NOT NULL REFERENCES staff (id),
  starts_at    timestamptz NOT NULL,
  reason       text
);

-- Direct debits for owners on a care plan.
CREATE TABLE payment_mandates (
  id           uuid PRIMARY KEY,
  practice_id  uuid NOT NULL REFERENCES practices (id),
  owner_id     uuid NOT NULL REFERENCES owners (id),
  iban         text NOT NULL,
  monthly_eur  integer NOT NULL
);
