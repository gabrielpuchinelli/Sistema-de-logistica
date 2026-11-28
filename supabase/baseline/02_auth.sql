-- Executar após 01_public_schema.sql e antes de criar usuários.
BEGIN;
CREATE TRIGGER on_auth_user_created
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.create_profile_for_user();
COMMIT;
