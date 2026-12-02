#!/bin/bash
# Publica TODOmás en GitHub Pages: marca la versión, hace commit de lo cambiado y lo sube.
# Las pestañas abiertas con una versión vieja se actualizan solas (ver useNewVersion en js/main.js).
# Uso:  scripts/publicar.sh <<'MSG'
#       Mensaje del commit
#       MSG
set -euo pipefail
cd "$(dirname "$0")/.."
MSG=$(cat)
[ -n "$MSG" ] || { echo "Falta el mensaje del commit (por la entrada estándar)."; exit 1; }
V=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '%s\n' "$V" > version.txt
printf "// Versión publicada: la escribe scripts/publicar.sh en cada publicación.\n// La app la compara con version.txt (sin caché) para saber si quedó con código viejo.\nexport const VERSION = '%s';\n" "$V" > js/version.js
# solo lo que ya es parte del proyecto (los archivos nuevos se agregan a mano con git add antes)
git add -u
git add version.txt js/version.js
printf '%s\n' "$MSG" | git commit -q -F -
GIT_TERMINAL_PROMPT=0 git push -q origin main
echo "Subido $(git log --oneline -1). Esperando que GitHub Pages lo publique…"
URL=$(git remote get-url origin | sed -E 's#.*github.com[:/]([^/]+)/([^/.]+)(\.git)?#https://\1.github.io/\2#')
for i in $(seq 1 30); do
  if [ "$(curl -s "$URL/version.txt?nc=$RANDOM$i" | tr -d '[:space:]')" = "$V" ]; then echo "Publicado: versión $V"; exit 0; fi
  sleep 10
done
echo "GitHub Pages todavía no muestra la versión $V (revisa en unos minutos)."
