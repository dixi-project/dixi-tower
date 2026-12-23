#!/usr/bin/env bash
# Las apps de escritorio se construyen y se adjuntan a cada release de GitHub.
#
# Contrato que fijan estas pruebas:
#   .github/scripts/app-macos.sh   construye la app de macOS (apps/macos/build.sh, o la orden de
#             DIXI_BUILD_MACOS) y deja el .dmg en DIXI_MACOS_SALIDA:
#               - sin MACOS_CERTIFICADO_P12: firma ad hoc y avisa con ::warning:: (sin notarizar);
#               - con certificado (MACOS_CERTIFICADO_P12 en base64, MACOS_CERTIFICADO_CLAVE y
#                 MACOS_IDENTIDAD): lo importa en un llavero temporal, firma con DIXI_MACOS_IDENTIDAD
#                 y borra el llavero al terminar, también si falla;
#               - certificado sin MACOS_IDENTIDAD: error;
#               - con MACOS_NOTARIA_APPLE_ID, MACOS_NOTARIA_CLAVE y MACOS_NOTARIA_EQUIPO además:
#                 notariza el .dmg (notarytool --wait, debe quedar Accepted) y le grapa el ticket;
#                 si Apple lo rechaza, error con el registro de notarytool;
#               - con certificado y sin la notaría: firma y avisa de que no está notarizada.
#   release.yml   trabajos app-macos (macOS), app-linux (Ubuntu) y app-windows (Windows) después de construir, solo sobre
#             la etiqueta, sin permiso de escritura y sin secretos dentro de los `run`; suben el
#             .dmg, el .deb, la AppImage y el instalador .exe como artefactos; la release de GitHub los adjunta
#             (gh release upload --clobber) aunque una app falle, siempre que PyPI haya salido bien.
#
#   tests/release-apps.sh
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUION="$AQUI/.github/scripts/app-macos.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/dixi-tower-release-apps.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fallos=0
debe() { if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fallos=$((fallos + 1)); fi; }

echo "1. Firma y notarización de la app de macOS (con órdenes simuladas)"
[ -f "$GUION" ]; debe "existe .github/scripts/app-macos.sh" $?
bash -n "$GUION" 2>/dev/null; debe "su sintaxis es válida" $?

# Órdenes simuladas: anotan cómo se las llamó en $T/llamadas.
mkdir -p "$T/bin"
cat > "$T/bin/construir" <<'EOF'
#!/usr/bin/env bash
echo "construir identidad=${DIXI_MACOS_IDENTIDAD:-}" >> "$LLAMADAS"
mkdir -p "$DIXI_MACOS_SALIDA" && echo dmg > "$DIXI_MACOS_SALIDA/DixiTower-1.2.3.dmg"
EOF
cat > "$T/bin/security" <<'EOF'
#!/usr/bin/env bash
echo "security $*" >> "$LLAMADAS"
case "$1" in list-keychains) [ "${2:-}" = -d ] && [ $# -le 3 ] && echo '    "/Users/x/Library/Keychains/login.keychain-db"' ;; esac
exit 0
EOF
cat > "$T/bin/xcrun" <<'EOF'
#!/usr/bin/env bash
echo "xcrun $*" >> "$LLAMADAS"
if [ "$1 $2" = "notarytool submit" ]; then
  echo "{\"id\":\"abc-123\",\"status\":\"${NOTARIA_ESTADO:-Accepted}\",\"message\":\"listo\"}"
elif [ "$1 $2" = "notarytool log" ]; then
  echo "registro de notarytool: firma inválida"
fi
exit 0
EOF
chmod +x "$T/bin/"*
P12="$(printf 'certificado de prueba' | base64)"

correr() {  # correr <nombre> [VAR=valor ...]
  local n="$1"; shift
  rm -rf "$T/$n"; mkdir -p "$T/$n"
  : > "$T/$n/llamadas"
  env -i HOME="$T/$n" PATH="$T/bin:/usr/bin:/bin" TMPDIR="$T/$n" LLAMADAS="$T/$n/llamadas" \
    DIXI_BUILD_MACOS="$T/bin/construir" DIXI_MACOS_SALIDA="$T/$n/dist" "$@" \
    bash "$GUION" > "$T/$n/salida" 2>&1
}
llamo() { grep -q -- "$2" "$T/$1/llamadas"; }

correr sin; r=$?
[ $r = 0 ] && llamo sin "construir identidad=$"; debe "sin certificado: construye con firma ad hoc" $?
grep -q '^::warning::' "$T/sin/salida"; debe "y avisa con ::warning::" $?
! llamo sin "security" && ! llamo sin "notarytool"; debe "sin llavero ni notarización" $?
[ -f "$T/sin/dist/DixiTower-1.2.3.dmg" ]; debe "deja el .dmg en DIXI_MACOS_SALIDA" $?

FIRMA=(MACOS_CERTIFICADO_P12="$P12" MACOS_CERTIFICADO_CLAVE=clave-p12 "MACOS_IDENTIDAD=Developer ID Application: Dixi (TEAM123)")
NOTARIA=(MACOS_NOTARIA_APPLE_ID=apple@example.com MACOS_NOTARIA_CLAVE=clave-app MACOS_NOTARIA_EQUIPO=TEAM123)

correr completo "${FIRMA[@]}" "${NOTARIA[@]}"; r=$?
[ $r = 0 ]; debe "con todos los secretos termina bien" $?
llamo completo "security create-keychain" && llamo completo "security import .* -P clave-p12"; debe "importa el certificado en un llavero temporal" $?
llamo completo "security set-key-partition-list"; debe "y deja que codesign use la clave sin preguntar" $?
llamo completo "construir identidad=Developer ID Application: Dixi (TEAM123)"; debe "firma con MACOS_IDENTIDAD" $?
llamo completo "notarytool submit .*DixiTower-1.2.3.dmg" && llamo completo "--wait" \
  && llamo completo "--apple-id apple@example.com" && llamo completo "--team-id TEAM123"; debe "notariza el .dmg y espera el resultado" $?
llamo completo "stapler staple .*DixiTower-1.2.3.dmg"; debe "grapa el ticket al .dmg" $?
llamo completo "security delete-keychain"; debe "borra el llavero temporal" $?
! grep -q 'clave-p12\|clave-app' "$T/completo/salida"; debe "no imprime las claves" $?
[ -z "$(ls "$T/completo" | grep -i '\.p12$')" ] && ! find "$T/completo" -name '*.p12' | grep -q .; debe "no deja el .p12 en disco" $?

correr rechazo "${FIRMA[@]}" "${NOTARIA[@]}" NOTARIA_ESTADO=Invalid; r=$?
[ $r != 0 ]; debe "si Apple rechaza la notarización: error" $?
grep -q 'firma inválida' "$T/rechazo/salida" && ! llamo rechazo "stapler staple"; debe "muestra el registro de notarytool y no grapa" $?
llamo rechazo "security delete-keychain"; debe "y borra el llavero aunque falle" $?

correr sin-notaria "${FIRMA[@]}"; r=$?
[ $r = 0 ] && llamo sin-notaria "construir identidad=Developer ID" && ! llamo sin-notaria "notarytool"; debe "certificado sin la notaría: firma sin notarizar" $?
grep -q '^::warning::' "$T/sin-notaria/salida"; debe "y avisa de que no está notarizada" $?

correr sin-identidad MACOS_CERTIFICADO_P12="$P12" MACOS_CERTIFICADO_CLAVE=clave-p12; r=$?
[ $r != 0 ] && ! llamo sin-identidad "construir"; debe "certificado sin MACOS_IDENTIDAD: error antes de construir" $?

echo "2. release.yml"
if ! python3 -c "import yaml" 2>/dev/null; then
  echo "  (omitido: falta PyYAML; en ubuntu-latest viene instalado)"
else
python3 - "$AQUI/.github/workflows/release.yml" <<'PY' || fallos=$((fallos + 1))
import re, sys, yaml
f = 0
def debe(n, c):
    global f
    print(("  ok   " if c else "  FAIL ") + n); f += 0 if c else 1
w = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
jobs = w["jobs"]
def lista(x): return x if isinstance(x, list) else [x]
def runs(j): return "\n".join(str(s.get("run", "")) for s in j.get("steps", []))
def subidas(j): return [s for s in j.get("steps", []) if str(s.get("uses", "")).startswith("actions/upload-artifact")]

for nombre, so in (("app-macos", "macos"), ("app-linux", "ubuntu"), ("app-windows", "windows")):
    j = jobs.get(nombre)
    debe(f"existe el trabajo {nombre}", j is not None)
    if not j: continue
    debe(f"{nombre} corre en {so}", str(j.get("runs-on", "")).startswith(so))
    debe(f"{nombre} va después de construir", "construir" in lista(j.get("needs")))
    cond = str(j.get("if", ""))
    debe(f"{nombre} solo corre sobre la etiqueta con publicar=true", "publicar" in cond and "true" in cond and "tag" in cond)
    co = [s for s in j.get("steps", []) if str(s.get("uses", "")).startswith("actions/checkout")]
    debe(f"{nombre} trabaja sobre la etiqueta", bool(co) and "etiqueta" in str((co[0].get("with") or {}).get("ref", "")))
    debe(f"{nombre} no puede escribir en el repositorio", (j.get("permissions") or {}).get("contents", "read") == "read")
    debe(f"{nombre} tiene límite de tiempo", isinstance(j.get("timeout-minutes"), int))
    debe(f"{nombre} sube un artefacto app-*", any(str((s.get("with") or {}).get("name", "")).startswith("app-") for s in subidas(j)))

m = jobs.get("app-macos", {})
debe("app-macos usa .github/scripts/app-macos.sh", ".github/scripts/app-macos.sh" in runs(m))
texto = yaml.safe_dump(m)
secretos = ["MACOS_CERTIFICADO_P12", "MACOS_CERTIFICADO_CLAVE", "MACOS_IDENTIDAD",
            "MACOS_NOTARIA_APPLE_ID", "MACOS_NOTARIA_CLAVE", "MACOS_NOTARIA_EQUIPO"]
debe("app-macos recibe los seis secretos de firma y notarización", all(f"secrets.{s}" in texto for s in secretos))
debe("app-macos sube el .dmg", any(".dmg" in str((s.get("with") or {}).get("path", "")) for s in subidas(m)))

l = jobs.get("app-linux", {})
rl = runs(l)
debe("app-linux construye el .deb y la AppImage", "apps/linux/build-deb.sh" in rl and "apps/linux/build-appimage.sh" in rl)
debe("app-linux usa appimagetool sin FUSE", "APPIMAGE_EXTRACT_AND_RUN" in yaml.safe_dump(l))
rutas = " ".join(str((s.get("with") or {}).get("path", "")) for s in subidas(l))
debe("app-linux sube el .deb y la AppImage", ".deb" in rutas and ".AppImage" in rutas)

w = jobs.get("app-windows", {})
rw = runs(w)
debe("app-windows compila apps/windows/dixi-tower.iss con la versión", "apps/windows/dixi-tower.iss" in rw and "/DVersion=" in rw)
debe("app-windows sube el instalador .exe", any("-setup.exe" in str((s.get("with") or {}).get("path", "")) for s in subidas(w)))

todos = "\n".join(runs(j) for j in jobs.values())
debe("ningún `run` lleva secretos dentro (van por env)", "secrets." not in todos)

g = jobs.get("release-github", {})
n = lista(g.get("needs"))
debe("la release de GitHub espera a las tres apps y a PyPI", {"app-macos", "app-linux", "app-windows", "pypi"} <= set(n))
cond = str(g.get("if", ""))
debe("y se crea aunque una app falle, si PyPI salió bien", "always()" in cond and re.search(r"needs\.pypi\.result\s*==\s*'success'", cond) is not None)
debe("descarga los artefactos de las apps", any(str(s.get("uses", "")).startswith("actions/download-artifact") and "app-" in str(s.get("with") or {}) for s in g.get("steps", [])))
rg = runs(g)
debe("los adjunta a la release (gh release upload --clobber)", "gh release upload" in rg and "--clobber" in rg)
debe("avisa si falta alguna app", "::warning::" in rg)
debe("adjunta también el instalador de Windows", "apps-dist/*-setup.exe" in rg and "needs.app-windows.result" in yaml.safe_dump(g))
sys.exit(1 if f else 0)
PY
fi

echo
if [ "$fallos" = 0 ]; then echo "Todo pasó."; exit 0; else echo "Hubo fallos."; exit 1; fi
