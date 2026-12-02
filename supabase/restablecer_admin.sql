-- =====================================================================
--  TODOmás · restablecer_admin.sql
--  Si el admin olvida su contraseña (los emails están apagados y nadie
--  más puede restablecérsela desde la app).
--
--  Genera una contraseña temporal que aparece SOLO en el resultado.
--  Al entrar con ella, la app obliga a elegir una nueva.
--  No la mandes por chat ni la guardes: úsala una vez y cámbiala.
-- =====================================================================

with yo as (
  select id, email from public.profiles
  where role = 'admin' and active
  order by created_at
  limit 1
), temporal as (
  -- 12 caracteres al azar, sin letras que se confunden (i, l, o, I, L, O, 0, 1)
  select string_agg(substr('abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789',
                           1 + get_byte(b.bytes, g.i) % 54, 1), '' order by g.i) as clave
  from (select extensions.gen_random_bytes(12) as bytes) b, generate_series(0, 11) as g(i)
), cambio as (
  update auth.users u
  set encrypted_password = extensions.crypt(temporal.clave, extensions.gen_salt('bf')),
      updated_at = now()
  from yo, temporal
  where u.id = yo.id
  returning u.id
), obligar as (
  update public.profiles p
  set must_change_password = true
  from cambio
  where p.id = cambio.id
  returning p.id
)
select yo.email as cuenta, temporal.clave as contrasena_temporal
from yo, temporal, obligar;
