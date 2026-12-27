#!/bin/sh
# boltDyinstall.sh - Instala bolt.diy + Ollama con un modelo rapido local.
#
# Uso local:
#   ./boltDyinstall.sh [--dir DIR] [--model MODELO] [--no-start]
#                    [--skip-ollama] [--skip-model]
#
# Por curl:
#   curl -fsSL https://raw.githubusercontent.com/Balisman66/fix/main/boltDyinstall.sh | sh
#
# Que hace:
#   1. Clona (o actualiza) bolt.diy en --dir (def.: ~/bolt.diy).
#   2. Instala dependencias con el pnpm fijado por el proyecto.
#   3. Instala Ollama si falta, arranca el servidor y descarga el modelo
#      con "ollama pull <modelo>" (def.: llama3.2:3b, tool-calling decente;
#      ver recomendacion abajo).
#   4. Deja la UI de bolt.diy en el puerto 5173 con Ollama ya
#      preseleccionado (pagina /bolt-preselect.html) y el comando
#      permanente "bolt run" en ~/.local/bin (salvo --no-start).
#
# Modelos y tool-calling: bolt.diy necesita un modelo que emita tool
# calls de forma fiable (los 0.5B-1B locales fallan: probado). Local
# recomendado: llama3.2:3b (equilibrio) o qwen2.5-coder:7b (mas fuerte
# para codigo, mas pesado). Mejor fiabilidad: nube con tu clave
# (Claude, GPT, Gemini o Groq) seleccionada en la propia UI.
set -eu

REPO_URL="https://github.com/stackblitz-labs/bolt.diy.git"
INSTALL_DIR="${BOLTDIY_DIR:-}"
MODEL="${BOLTDIY_MODEL:-llama3.2:3b}"
NO_START=0
SKIP_OLLAMA=0
SKIP_MODEL=0
OLLAMA_URL="http://127.0.0.1:11434"

info() { printf '%s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

usage() {
    cat <<EOF
Uso: ./boltDyinstall.sh [opciones]
     curl -fsSL https://raw.githubusercontent.com/Balisman66/fix/main/boltDyinstall.sh | sh

  --dir DIR        Donde instalar bolt.diy (def.: \$BOLTDIY_DIR o ~/bolt.diy)
  --model MODELO   Modelo de Ollama (def.: $MODEL)
  --no-start       Instalar sin arrancar los servidores
  --skip-ollama    No instalar/arrancar Ollama ni descargar el modelo
  --skip-model     Ollama si, pero sin descargar el modelo
  -h, --help       Esta ayuda

Tras instalar, en cualquier momento:
  bolt run         Arranca/reutiliza Ollama + bolt.diy y abre la UI
                   con Ollama y el modelo ya preseleccionados.
Los modelos se descargan con: ollama pull <modelo>
Tool-calling fiable: local llama3.2:3b / qwen2.5-coder:7b; mejor aun
un modelo cloud (Claude/GPT/Gemini/Groq) con tu clave en la UI.

Requiere: git, Node >= 22.12 (con corepack o pnpm) y curl (solo para
instalar Ollama si falta).
EOF
}

if [ -z "$INSTALL_DIR" ]; then
    INSTALL_DIR="${HOME:-/tmp}/bolt.diy"
fi
export PATH="/usr/local/bin:$PATH"

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --dir)
            [ $# -ge 2 ] || die "--dir necesita un directorio"
            INSTALL_DIR=$2
            shift
            ;;
        --dir=*)
            INSTALL_DIR=${1#*=}
            ;;
        --model)
            [ $# -ge 2 ] || die "--model necesita un nombre de modelo"
            MODEL=$2
            shift
            ;;
        --model=*)
            MODEL=${1#*=}
            ;;
        --no-start)
            NO_START=1
            ;;
        --skip-ollama)
            SKIP_OLLAMA=1
            SKIP_MODEL=1
            ;;
        --skip-model)
            SKIP_MODEL=1
            ;;
        --)
            shift
            break
            ;;
        *)
            die "Opcion no soportada: $1 (usa --help)"
            ;;
    esac
    shift
done

http_ok() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsS --max-time 3 "$1" >/dev/null 2>&1
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 3 -O /dev/null "$1" 2>/dev/null
    else
        return 1
    fi
}

bolt_ready() {
    http_ok "http://127.0.0.1:5173/" || http_ok "http://[::1]:5173/"
}

command -v git >/dev/null 2>&1 || die "git no encontrado; instalalo y reintenta."
command -v node >/dev/null 2>&1 || die "Node.js no encontrado; instala Node >= 22.12 y reintenta."
node_major=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || printf '0')
case "$node_major" in
    ''|*[!0-9]*)
        node_major=0
        ;;
esac
if [ "$node_major" -lt 22 ]; then
    die "bolt.diy requiere Node >= 22.12 (tienes $(node --version 2>/dev/null))."
fi

if command -v corepack >/dev/null 2>&1; then
    PNPM_CMD="corepack pnpm"
elif command -v pnpm >/dev/null 2>&1; then
    PNPM_CMD="pnpm"
else
    die "Ni corepack ni pnpm encontrados; instala Node con corepack o pnpm."
fi

step "bolt.diy en $INSTALL_DIR"
if [ -f "$INSTALL_DIR/package.json" ] && [ -d "$INSTALL_DIR/.git" ]; then
    info "Ya existe: actualizando con git pull --ff-only"
    git -C "$INSTALL_DIR" pull --ff-only || warn "git pull fallo; continuo con la copia local"
elif [ -e "$INSTALL_DIR" ] && [ -n "$(ls -A "$INSTALL_DIR" 2>/dev/null)" ]; then
    die "$INSTALL_DIR existe y no es un clon de bolt.diy; usa --dir con otra ruta."
else
    mkdir -p "$(dirname "$INSTALL_DIR")"
    git clone --depth 1 "$REPO_URL" "$INSTALL_DIR"
fi

cd "$INSTALL_DIR"
step "Instalando dependencias (pnpm)"
# PNPM_CMD lleva dos palabras en el caso corepack: splitting buscado.
# shellcheck disable=SC2086
$PNPM_CMD install --frozen-lockfile

step "Pre-seleccion de Ollama en la UI (/bolt-preselect.html)"
mkdir -p public
cat > public/bolt-preselect.html <<'PRESELECT_EOF'
<!doctype html>
<html lang="es"><head><meta charset="utf-8"><title>bolt run</title></head>
<body>
<p>Pre-seleccionando Ollama en bolt.diy...</p>
<script>
(function () {
  var model = "__BOLT_MODEL__";
  try {
    var key = 'provider_settings';
    var cur = {};
    try { cur = JSON.parse(localStorage.getItem(key) || '{}') || {}; } catch (e) { cur = {}; }
    var prev = (cur.Ollama && cur.Ollama.settings) || {};
    cur.Ollama = Object.assign({}, cur.Ollama, { settings: Object.assign({}, prev, { enabled: true, baseUrl: 'http://127.0.0.1:11434' }) });
    localStorage.setItem(key, JSON.stringify(cur));
    var auto = [];
    try { auto = JSON.parse(localStorage.getItem('auto_enabled_providers') || '[]') || []; } catch (e) { auto = []; }
    if (auto.indexOf('Ollama') < 0) auto.push('Ollama');
    localStorage.setItem('auto_enabled_providers', JSON.stringify(auto));
    document.cookie = 'selectedProvider=Ollama; path=/; max-age=2592000';
    document.cookie = 'selectedModel=' + encodeURIComponent(model) + '; path=/; max-age=2592000';
  } catch (e) {}
  window.location.replace('/');
})();
</script>
<p>Si no redirige, <a href="/">abre bolt.diy</a>.</p>
</body></html>
PRESELECT_EOF
preselect_tmp="public/.bolt-preselect.tmp.$$"
sed "s|__BOLT_MODEL__|$MODEL|g" public/bolt-preselect.html >"$preselect_tmp" && mv "$preselect_tmp" public/bolt-preselect.html
if [ -d .git ]; then
    grep -qxF "/public/bolt-preselect.html" .git/info/exclude 2>/dev/null || printf '%s\n' "/public/bolt-preselect.html" >>.git/info/exclude
fi

step "Comando permanente: bolt run"
bolt_bin_dir="${BOLT_BIN_DIR:-${HOME:-/tmp}/.local/bin}"
bolt_shim_path="$bolt_bin_dir/bolt"
bolt_abs_dir=$(pwd -P)
mkdir -p "$bolt_bin_dir"
bolt_shim_tmp="$bolt_shim_path.tmp.$$"
cat > "$bolt_shim_tmp" <<'BOLT_SHIM_EOF'
#!/bin/sh
# bolt - comando permanente generado por boltDyinstall.sh
BOLT_DIR="__BOLT_DIR__"
MODEL="__MODEL__"
PNPM_CMD="__PNPM_CMD__"
OLLAMA_URL="http://127.0.0.1:11434"
set -u
if [ "${1:-}" != "run" ]; then
    printf 'Uso: bolt run\n' >&2
    exit 2
fi
shift
if [ $# -gt 0 ]; then
    printf 'AVISO: argumentos extra ignorados: %s\n' "$*" >&2
fi
http_ok() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsS --max-time 3 "$1" >/dev/null 2>&1
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 3 -O /dev/null "$1" 2>/dev/null
    else
        return 1
    fi
}
bolt_ready() {
    http_ok "http://127.0.0.1:5173/" || http_ok "http://[::1]:5173/"
}
if ! command -v ollama >/dev/null 2>&1; then
    printf 'ERROR: ollama no encontrado; ejecuta boltDyinstall.sh\n' >&2
    exit 1
fi
if ! http_ok "$OLLAMA_URL/api/version"; then
    printf '%s\n' "Arrancando ollama serve..."
    OLLAMA_ORIGINS='*' nohup ollama serve >"$BOLT_DIR/ollama.log" 2>&1 &
    attempt=0
    while [ $attempt -lt 30 ]; do
        http_ok "$OLLAMA_URL/api/version" && break
        attempt=$((attempt + 1))
        sleep 1
    done
fi
if ! ollama list 2>/dev/null | awk 'NR>1{print $1}' | grep -Fxq "$MODEL"; then
    printf 'Descargando modelo con: ollama pull %s\n' "$MODEL"
    ollama pull "$MODEL" || exit 1
fi
if ! bolt_ready; then
    printf '%s\n' "Arrancando bolt.diy..."
    (cd "$BOLT_DIR" && OLLAMA_API_BASE_URL="$OLLAMA_URL" nohup $PNPM_CMD run dev >"$BOLT_DIR/bolt-dev.log" 2>&1 &)
    attempt=0
    while [ $attempt -lt 90 ]; do
        bolt_ready && break
        attempt=$((attempt + 1))
        sleep 1
    done
fi
if ! bolt_ready; then
    printf 'ERROR: bolt.diy no responde; revisa %s/bolt-dev.log\n' "$BOLT_DIR" >&2
    exit 1
fi
url="http://localhost:5173/bolt-preselect.html"
printf 'bolt.diy listo: %s (Ollama ya preseleccionado)\n' "$url"
if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 &
elif [ "$(uname -s 2>/dev/null)" = "Darwin" ] && command -v open >/dev/null 2>&1; then
    open "$url" >/dev/null 2>&1 &
fi
exit 0
BOLT_SHIM_EOF
sed -e "s|__BOLT_DIR__|$bolt_abs_dir|g" -e "s|__MODEL__|$MODEL|g" -e "s|__PNPM_CMD__|$PNPM_CMD|g" "$bolt_shim_tmp" >"$bolt_shim_path.tmp2"
mv "$bolt_shim_path.tmp2" "$bolt_shim_path"
rm -f "$bolt_shim_tmp"
chmod +x "$bolt_shim_path"
info "Comando 'bolt run' instalado en $bolt_shim_path"

if [ "$SKIP_OLLAMA" -eq 0 ]; then
    step "Ollama + modelo $MODEL"
    if ! command -v ollama >/dev/null 2>&1; then
        command -v curl >/dev/null 2>&1 || die "curl es necesario para instalar Ollama (sin el, instala Ollama a mano)."
        info "Instalando Ollama"
        curl -fsSL https://ollama.com/install.sh | sh
    fi
    if ! http_ok "$OLLAMA_URL/api/version"; then
        info "Arrancando ollama serve (log: $INSTALL_DIR/ollama.log)"
        OLLAMA_ORIGINS='*' nohup ollama serve >"$INSTALL_DIR/ollama.log" 2>&1 &
        echo $! >"$INSTALL_DIR/ollama.pid"
        attempt=0
        while [ $attempt -lt 30 ]; do
            http_ok "$OLLAMA_URL/api/version" && break
            attempt=$((attempt + 1))
            sleep 1
        done
    fi
    if http_ok "$OLLAMA_URL/api/version"; then
        if [ "$SKIP_MODEL" -eq 0 ]; then
            ollama pull "$MODEL" || warn "No se pudo descargar $MODEL; continuo sin el modelo."
        else
            info "Saltando descarga del modelo (--skip-model)"
        fi
    else
        warn "Ollama no responde en $OLLAMA_URL; revisa $INSTALL_DIR/ollama.log"
    fi
else
    step "Ollama omitido (--skip-ollama)"
fi

if [ "$NO_START" -eq 0 ]; then
    step "Arrancando bolt.diy en el puerto 5173"
    if bolt_ready; then
        info "La UI ya esta sirviendo en el puerto 5173; no se arranca otra."
    else
        OLLAMA_API_BASE_URL="$OLLAMA_URL" nohup $PNPM_CMD run dev >"$INSTALL_DIR/bolt-dev.log" 2>&1 &
        echo $! >"$INSTALL_DIR/bolt.pid"
        attempt=0
        while [ $attempt -lt 90 ]; do
            bolt_ready && break
            attempt=$((attempt + 1))
            sleep 1
        done
        if bolt_ready; then
            info "bolt.diy listo."
        else
            warn "La UI aun no responde; revisa $INSTALL_DIR/bolt-dev.log"
        fi
    fi
fi

cat <<EOF

Instalacion terminada.

  bolt.diy : $INSTALL_DIR
  Ollama   : $OLLAMA_URL (modelo: $MODEL, descargado con ollama pull)
  UI       : http://localhost:5173/bolt-preselect.html
             (preselecciona Ollama + $MODEL y redirige a la UI)

Comando permanente:
  bolt run         Arranca/reutiliza Ollama + bolt.diy y abre la UI
                   ya preseleccionada (shim en $bolt_shim_path).

Modelos: ollama pull <modelo> para descargar otros. Para tool-calling
fiable en bolt.diy: local llama3.2:3b o qwen2.5-coder:7b; mejor aun un
modelo cloud (Claude/GPT/Gemini/Groq) con tu clave en la propia UI.
Si abres la UI desde otro equipo, reenvia tambien el puerto 11434.

Arranque manual:
  ollama serve
  cd "$INSTALL_DIR" && OLLAMA_API_BASE_URL=$OLLAMA_URL $PNPM_CMD run dev

Logs: $INSTALL_DIR/ollama.log , $INSTALL_DIR/bolt-dev.log
EOF
if [ "$NO_START" -eq 1 ]; then
    printf '%s\n' "(--no-start: servidores no arrancados)"
fi
