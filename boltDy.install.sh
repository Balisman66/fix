#!/bin/sh
# boltDy.install.sh - Instala bolt.diy + Ollama con un modelo rapido local.
#
# Uso local:
#   ./boltDy.install.sh [--dir DIR] [--model MODELO] [--no-start]
#                    [--skip-ollama] [--skip-model]
#
# Por curl:
#   curl -fsSL https://raw.githubusercontent.com/Balisman66/fix/main/boltDy.install.sh | sh
#
# Que hace:
#   1. Clona (o actualiza) bolt.diy en --dir (def.: ~/bolt.diy).
#   2. Instala dependencias con el pnpm fijado por el proyecto.
#   3. Instala Ollama si falta, arranca el servidor y descarga un
#      modelo coder pequeno y rapido (def.: qwen2.5-coder:0.5b).
#   4. Arranca la UI de bolt.diy en el puerto 5173 (salvo --no-start).
# En la UI: Settings -> proveedor Ollama -> modelo indicado.
set -eu

REPO_URL="https://github.com/stackblitz-labs/bolt.diy.git"
INSTALL_DIR="${BOLTDIY_DIR:-}"
MODEL="${BOLTDIY_MODEL:-qwen2.5-coder:0.5b}"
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
Uso: ./boltDy.install.sh [opciones]
     curl -fsSL https://raw.githubusercontent.com/Balisman66/fix/main/boltDy.install.sh | sh

  --dir DIR        Donde instalar bolt.diy (def.: \$BOLTDIY_DIR o ~/bolt.diy)
  --model MODELO   Modelo de Ollama (def.: $MODEL)
  --no-start       Instalar sin arrancar los servidores
  --skip-ollama    No instalar/arrancar Ollama ni descargar el modelo
  --skip-model     Ollama si, pero sin descargar el modelo
  -h, --help       Esta ayuda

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
  Ollama   : $OLLAMA_URL (modelo: $MODEL)
  UI       : http://localhost:5173

En la UI: Settings -> proveedor Ollama -> modelo $MODEL.
Si abres la UI desde otro equipo, reenvia tambien el puerto 11434.

Arranque manual:
  ollama serve
  cd "$INSTALL_DIR" && OLLAMA_API_BASE_URL=$OLLAMA_URL $PNPM_CMD run dev

Logs: $INSTALL_DIR/ollama.log , $INSTALL_DIR/bolt-dev.log
EOF
if [ "$NO_START" -eq 1 ]; then
    printf '%s\n' "(--no-start: servidores no arrancados)"
fi
