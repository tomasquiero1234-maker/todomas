#!/bin/bash
# Corre un archivo SQL en el Supabase de TODOmás (Management API), como el SQL Editor.
# El token vive en el Llavero (servicio todomas-supabase-token); nunca se muestra.
# Uso: scripts/sql.sh supabase/07_pendientes_en_conjunto.sql
set -euo pipefail
REF=lbyztwnzebkesvhuvdfi
TOKEN=$(security find-generic-password -s todomas-supabase-token -a todomas -w 2>/dev/null) || {
  echo "Falta el token en el Llavero (servicio todomas-supabase-token)." >&2; exit 1; }
python3 -I -c 'import json,sys; print(json.dumps({"query": open(sys.argv[1], encoding="utf-8").read()}))' "$1" |
  curl -sS -X POST "https://api.supabase.com/v1/projects/$REF/database/query" \
    -H @<(printf 'Authorization: Bearer %s\n' "$TOKEN") \
    -H "Content-Type: application/json" --data-binary @-
echo
