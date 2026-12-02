"""Pone una contraseña temporal a la cuenta del admin de TODOmás y la deja en el
portapapeles (nunca se imprime). Al entrar, la app obliga a elegir una nueva.
El token de Supabase se lee del Llavero (servicio todomas-supabase-token)."""
import json, secrets, subprocess, urllib.request, urllib.error

REF = 'lbyztwnzebkesvhuvdfi'
ABC = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789'

token = subprocess.run(['security', 'find-generic-password', '-s', 'todomas-supabase-token', '-a', 'todomas', '-w'],
                       capture_output=True, text=True, check=True).stdout.strip()
clave = ''.join(secrets.choice(ABC) for _ in range(12))
sql = f"""
with yo as (
  select id, email from public.profiles where role = 'admin' and active order by created_at limit 1
), cambio as (
  update auth.users u set encrypted_password = extensions.crypt('{clave}', extensions.gen_salt('bf')), updated_at = now()
  from yo where u.id = yo.id returning u.id
), obligar as (
  update public.profiles p set must_change_password = true from cambio where p.id = cambio.id returning p.id
)
select yo.email as cuenta from yo, obligar;
"""
req = urllib.request.Request(f'https://api.supabase.com/v1/projects/{REF}/database/query',
                             data=json.dumps({'query': sql}).encode(), method='POST',
                             headers={'Authorization': f'Bearer {token}', 'Content-Type': 'application/json',
                                      'User-Agent': 'todomas-scripts'})
try:
    rows = json.load(urllib.request.urlopen(req, timeout=60))
except urllib.error.HTTPError as e:
    raise SystemExit(f'Error de Supabase {e.code}: {e.read().decode()[:300]}')
if not rows:
    raise SystemExit('No encontré la cuenta del admin: no cambié nada.')
subprocess.run(['pbcopy'], input=clave, text=True, check=True, env={'LC_ALL': 'en_US.UTF-8'})
print(f"Listo: contraseña temporal puesta a {rows[0]['cuenta']} y copiada al portapapeles.")
