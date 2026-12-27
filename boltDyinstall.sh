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
#   5. Adicional (solo Codespaces y si hay `gh`): registra el reenvio
#      privado del puerto 5173 (5173:15173, en segundo plano) para
#      que VS Code lo muestre en su pestana Ports al conectar a este
#      codespace. Es no bloqueante: si falla, solo avisa y bolt.diy
#      sigue en http://localhost:5173.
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
Adicional Codespaces/VS Code: dentro de un codespace con gh, el
puerto 5173 se registra como reenviado privado (5173:15173) para
que aparezca en la pestana Ports de VS Code al conectar a ese
codespace. Si aun no hay un VS Code conectado, desde aqui no se
puede forzar el aviso en tu app local de VS Code.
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
    localStorage.setItem('bolt_onboarding_completed', 'true');
    document.cookie = 'selectedProvider=Ollama; path=/; max-age=2592000';
    document.cookie = 'selectedModel=' + encodeURIComponent(model) + '; path=/; max-age=2592000';
  } catch (e) {}
  window.location.replace('/?preselect=1');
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

step "Vite: permitir hosts de Codespaces/tuneles (allowedHosts)"
if [ -f vite.config.ts ] && ! grep -q "allowedHosts" vite.config.ts; then
    if command -v python3 >/dev/null 2>&1; then
        python3 - <<'PYEOF'
import pathlib
p = pathlib.Path("vite.config.ts")
s = p.read_text()
old = "      headers: { 'Cross-Origin-Embedder-Policy': 'credentialless' },"
new = "      allowedHosts: ['localhost', '.app.github.dev', '.github.dev', '.trycloudflare.com'],\n" + old
if old in s:
    p.write_text(s.replace(old, new, 1))
    print("parche Vite aplicado")
else:
    print("WARN: no se encontro el punto de insercion en vite.config.ts")
PYEOF
    else
        warn "sin python3: anade allowedHosts a vite.config.ts a mano para usar la URL de Codespaces"
    fi
elif [ -f vite.config.ts ]; then
    info "vite.config.ts ya tiene allowedHosts; sin cambios"
fi

step "Vite: / sin preseleccionar -> /bolt-preselect.html (si no, onboarding bloquea la pagina)"
# Abrir la raiz directamente (VS Code Ports, tunel, marcador) sin pasar por
# /bolt-preselect.html deja la UI sin proveedor y con el modal de onboarding
# de primer uso encima (toda la pagina con pointer-events:none: las opciones
# se ven pero no responden). Este plugin redirige / a la preseleccion cuando
# aun no hay cookie selectedProvider; la preseleccion la deja y vuelve a /.
# preselect=1 evita el bucle si el navegador no guarda cookies.
if [ -f vite.config.ts ] && ! grep -q "boltPreselectRedirectPlugin" vite.config.ts; then
    if command -v python3 >/dev/null 2>&1; then
        python3 - <<'PYEOF'
import pathlib
p = pathlib.Path("vite.config.ts")
s = p.read_text()
plugin = r'''
function boltPreselectRedirectPlugin() {
  return {
    name: 'boltPreselectRedirectPlugin',
    configureServer(server: ViteDevServer) {
      server.middlewares.use((req, res, next) => {
        const url = req.url || '';
        const path = url.split('?')[0];
        const hasCookie = (req.headers.cookie || '').includes('selectedProvider=');
        const isHtml = (req.headers.accept || '').includes('text/html');
        if (
          req.method === 'GET' &&
          path === '/' &&
          isHtml &&
          !hasCookie &&
          !url.includes('preselect=1') &&
          !req.headers.upgrade
        ) {
          res.writeHead(302, { Location: '/bolt-preselect.html' });
          res.end();
          return;
        }
        next();
      });
    },
  };
}
'''
anchor = "      UnoCSS(),\n"
if anchor in s:
    p.write_text(s.replace(anchor, anchor + "      boltPreselectRedirectPlugin(),\n", 1).rstrip() + "\n" + plugin)
    print("parche Vite (redirect preselect) aplicado")
else:
    print("WARN: no se encontro el punto de insercion en vite.config.ts")
PYEOF
    else
        warn "sin python3: anade el redirect a /bolt-preselect.html a mano en vite.config.ts para usar la raiz de Codespaces/tuneles"
    fi
elif [ -f vite.config.ts ]; then
    info "vite.config.ts ya tiene el redirect a /bolt-preselect.html; sin cambios"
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
    printf 'Uso: bolt run [--tunnel]\n' >&2
    exit 2
fi
shift
TUNNEL=0
for arg in "$@"; do
    case "$arg" in
        --tunnel|--public) TUNNEL=1 ;;
        *) printf 'AVISO: argumento ignorado: %s\n' "$arg" >&2 ;;
    esac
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
# Adicional Codespaces/VS Code: registrar el reenvio privado del
# puerto 5173 (5173:15173) para que VS Code lo muestre en su
# pestana Ports al conectar a este codespace. No bloqueante.
codespace_forward_ok=0
if [ -n "${CODESPACE_NAME:-}" ] && command -v gh >/dev/null 2>&1; then
    gh_pid_file="$BOLT_DIR/gh-forward.pid"
    gh_pid=""
    if [ -f "$gh_pid_file" ]; then
        gh_pid=$(cat "$gh_pid_file" 2>/dev/null || true)
    fi
    if [ -n "$gh_pid" ] && kill -0 "$gh_pid" 2>/dev/null; then
        codespace_forward_ok=1
        printf '%s\n' "Codespaces: reenvio 5173 ya activo (gh pid $gh_pid)"
    else
        printf '%s\n' "Codespaces: registrando reenvio del puerto 5173 para VS Code..."
        nohup gh codespace ports forward 5173:15173 -c "$CODESPACE_NAME" >"$BOLT_DIR/gh-forward.log" 2>&1 &
        echo $! >"$gh_pid_file"
        attempt=0
        while [ $attempt -lt 15 ]; do
            if gh codespace ports --json sourcePort -c "$CODESPACE_NAME" 2>/dev/null | grep -q '5173'; then
                codespace_forward_ok=1
                break
            fi
            attempt=$((attempt + 1))
            sleep 1
        done
    fi
    if [ "$codespace_forward_ok" = "1" ]; then
        printf '%s\n' "  VS Code:     puerto 5173 reenviado; al conectar, revisa Ports > Open in Browser"
    else
        printf '  AVISO: no se pudo registrar el reenvio 5173 para VS Code; revisa %s/gh-forward.log\n' "$BOLT_DIR" >&2
    fi
fi
local_url="http://localhost:5173/bolt-preselect.html"
printf '\nbolt.diy listo (Ollama %s preseleccionado), escuchando en el puerto 5173\n' "$MODEL"
printf '  Local:       %s\n' "$local_url"
cs_name="${CODESPACE_NAME:-}"
cs_domain="${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-${GITHUB_CODESPACE_PORT_FORWARDING_DOMAIN:-}}"
if [ -n "$cs_name" ] && [ -n "$cs_domain" ]; then
    printf '  Codespaces:  https://%s-5173.%s/bolt-preselect.html\n' "$cs_name" "$cs_domain"
    printf '  En tu PC:    gh codespace ports forward 5173:5173 -c %s  (y abre http://localhost:5173)\n' "$cs_name"
    printf '  En VS Code:  pestana Ports > Forward Port 5173 > Open in Browser\n'
fi
lan_ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
if [ -z "$cs_name" ] && [ -n "$lan_ip" ]; then
    printf '  Red local:   http://%s:5173/bolt-preselect.html\n' "$lan_ip"
fi
if [ "$TUNNEL" = "1" ]; then
    tunnel_url=""
    if [ -f "$BOLT_DIR/cloudflared.log" ]; then
        tunnel_url=$(grep -oE 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com' "$BOLT_DIR/cloudflared.log" | head -n 1)
    fi
    if [ -z "$tunnel_url" ] || ! http_ok "$tunnel_url/"; then
        cf_bin=""
        if command -v cloudflared >/dev/null 2>&1; then
            cf_bin=$(command -v cloudflared)
        elif [ -x "${HOME:-/tmp}/.local/bin/cloudflared" ]; then
            cf_bin="${HOME:-/tmp}/.local/bin/cloudflared"
        else
            case "$(uname -m)" in
                x86_64|amd64) cf_arch=amd64 ;;
                aarch64|arm64) cf_arch=arm64 ;;
                *) cf_arch="" ;;
            esac
            if [ -n "$cf_arch" ] && [ "$(uname -s)" = "Linux" ]; then
                printf 'Instalando cloudflared (%s) para el tunel...\n' "$cf_arch"
                mkdir -p "${HOME:-/tmp}/.local/bin"
                curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$cf_arch" -o "${HOME:-/tmp}/.local/bin/cloudflared.tmp" && chmod +x "${HOME:-/tmp}/.local/bin/cloudflared.tmp" && mv "${HOME:-/tmp}/.local/bin/cloudflared.tmp" "${HOME:-/tmp}/.local/bin/cloudflared"
                cf_bin="${HOME:-/tmp}/.local/bin/cloudflared"
            fi
        fi
        if [ -n "$cf_bin" ] && [ -x "$cf_bin" ]; then
            printf 'Arrancando tunel Cloudflare (link publico, solo mientras corra)...\n'
            nohup "$cf_bin" tunnel --no-autoupdate --url http://127.0.0.1:5173 >"$BOLT_DIR/cloudflared.log" 2>&1 &
            echo $! >"$BOLT_DIR/cloudflared.pid"
            attempt=0
            while [ $attempt -lt 30 ]; do
                tunnel_url=$(grep -oE 'https://[a-zA-Z0-9.-]+\.trycloudflare\.com' "$BOLT_DIR/cloudflared.log" 2>/dev/null | head -n 1)
                [ -n "$tunnel_url" ] && break
                attempt=$((attempt + 1))
                sleep 1
            done
        fi
    fi
    if [ -n "$tunnel_url" ]; then
        printf '  Tunel:       %s/bolt-preselect.html\n' "$tunnel_url"
        printf '  AVISO: link publico sin login; no lo compartas. Cortar: kill $(cat %s/cloudflared.pid)\n' "$BOLT_DIR"
    else
        printf '  Tunel: no se pudo crear; revisa %s/cloudflared.log\n' "$BOLT_DIR" >&2
    fi
fi
printf '  Ctrl+clic en un link de arriba para abrirlo.\n'
if [ -z "$cs_name" ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$local_url" >/dev/null 2>&1 &
elif [ -z "$cs_name" ] && [ "$(uname -s 2>/dev/null)" = "Darwin" ] && command -v open >/dev/null 2>&1; then
    open "$local_url" >/dev/null 2>&1 &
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

# Adicional Codespaces/VS Code: registrar el reenvio privado del
# puerto 5173 (5173:15173) para que VS Code lo muestre en su
# pestana Ports al conectar a este codespace. No bloqueante.
if [ "$NO_START" -eq 0 ] && [ -n "${CODESPACE_NAME:-}" ] && command -v gh >/dev/null 2>&1; then
    step "Codespaces/VS Code (adicional): registrar reenvio del puerto 5173"
    if bolt_ready; then
        gh_pid_file="$INSTALL_DIR/gh-forward.pid"
        gh_pid=""
        if [ -f "$gh_pid_file" ]; then
            gh_pid=$(cat "$gh_pid_file" 2>/dev/null || true)
        fi
        if [ -n "$gh_pid" ] && kill -0 "$gh_pid" 2>/dev/null; then
            info "Reenvio 5173 ya activo (gh pid $gh_pid); VS Code lo mostrara en Ports."
        else
            nohup gh codespace ports forward 5173:15173 -c "$CODESPACE_NAME" >"$INSTALL_DIR/gh-forward.log" 2>&1 &
            echo $! >"$gh_pid_file"
            attempt=0
            cs_ok=0
            while [ $attempt -lt 15 ]; do
                if gh codespace ports --json sourcePort -c "$CODESPACE_NAME" 2>/dev/null | grep -q '5173'; then
                    cs_ok=1
                    break
                fi
                attempt=$((attempt + 1))
                sleep 1
            done
            if [ "$cs_ok" = "1" ]; then
                info "Puerto 5173 registrado (privado) para Codespaces; en VS Code: pestana Ports > 5173 > Open in Browser."
            else
                warn "No se pudo registrar el reenvio 5173 para VS Code; revisa $INSTALL_DIR/gh-forward.log (bolt.diy sigue en http://localhost:5173)"
            fi
        fi
    else
        warn "bolt.diy no responde aun; el reenvio se registrara al ejecutar 'bolt run'."
    fi
fi

cat <<EOF

Instalacion terminada.

  bolt.diy : $INSTALL_DIR
  Ollama   : $OLLAMA_URL (modelo: $MODEL, descargado con ollama pull)
  UI       : http://localhost:5173/bolt-preselect.html
             (preselecciona Ollama + $MODEL y redirige a la UI)

Comando permanente:
  bolt run         Arranca/reutiliza Ollama + bolt.diy, escucha en el
                   puerto 5173 e imprime el link en la terminal
                   (shim en $bolt_shim_path).
  bolt run --tunnel  Lo mismo + link publico .trycloudflare.com
                   impreso en la terminal (sin login; no compartir).

Adicional Codespaces/VS Code:
  Dentro de un codespace con gh, el puerto 5173 se registra como
  reenviado privado (5173:15173) para que aparezca en la pestana
  Ports de VS Code al conectar a este codespace. Pid/log:
  gh-forward.pid / gh-forward.log en $INSTALL_DIR.
  Desde aqui no se puede forzar el aviso en tu app
  local de VS Code si aun no esta conectada a este codespace.
  Cortar el reenvio: kill del pid guardado en gh-forward.pid.

Modelos: ollama pull <modelo> para descargar otros. Para tool-calling
fiable en bolt.diy: local llama3.2:3b o qwen2.5-coder:7b; mejor aun un
modelo cloud (Claude/GPT/Gemini/Groq) con tu clave en la propia UI.
Si abres la UI desde otro equipo, reenvia tambien el puerto 11434.

Arranque manual:
  ollama serve
  cd "$INSTALL_DIR" && OLLAMA_API_BASE_URL=$OLLAMA_URL $PNPM_CMD run dev

Logs: $INSTALL_DIR/ollama.log , $INSTALL_DIR/bolt-dev.log , $INSTALL_DIR/gh-forward.log
EOF
if [ "$NO_START" -eq 1 ]; then
    printf '%s\n' "(--no-start: servidores no arrancados)"
fi
