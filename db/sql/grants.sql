REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO parking_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vehicles, public.parking_stays TO parking_app;
GRANT USAGE, SELECT ON SEQUENCE public.parking_stays_id_seq TO parking_app;
