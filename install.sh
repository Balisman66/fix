#!/bin/sh
# install.sh - Instala @opencode/cli con npm y el modo "opencode random".
#
# Instalacion por curl:
#   curl -fsSL https://raw.githubusercontent.com/Balisman66/Inject/main/install.sh | sh
#
# En local:
#   ./install.sh
#
# Tras instalar:
#   opencode         -> CLI real, sin cambios (tu perfil normal)
#   opencode random  -> invitado nuevo en una maquina aleatoria temporal:
#                       HOME/XDG vacios y desechables, usuario y hostname
#                       aleatorios, timezone aleatoria. Con --tor usa
#                       proxychains/torify si estan instalados (IP de salida
#                       de Tor); sin eso, la IP publica sigue siendo la de
#                       tu conexion/VPN: solo se aisla la identidad local.
set -eu

INSTALL_URL="https://raw.githubusercontent.com/Balisman66/Inject/main/install.sh"

usage() {
    cat <<EOF
Uso:
  curl -fsSL $INSTALL_URL | sh
  ./install.sh

Instala unicamente:
  npm install -g @opencode/cli --allow-scripts=@opencode/cli --force

Y el wrapper de modo aleatorio (sin opciones en este instalador):
  opencode            CLI real, perfil normal
  opencode random     Perfil vacio de invitado, maquina/usuario aleatorios
  opencode-random     Igual que lo anterior, sin subcomando
  /guestNew <tarea>   Comando extra del chat: reset como invitado nuevo
                      (lo instala en tu config global y lo siembra en
                      cada perfil random)

Requiere Node.js/npm en el PATH.
Env: OPENCODE_RANDOM_BIN_DIR (def.: ~/.local/bin) para el wrapper.
EOF
}

if [ $# -gt 1 ]; then
    printf 'ERROR: demasiados argumentos\n' >&2
    usage >&2
    exit 2
fi

case "${1:-}" in
    "")
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'ERROR: opcion no soportada: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
esac

# Si npm no esta en el PATH (habitual con curl | sh y nvm), buscarlo
# en las rutas conocidas sin instalar nada mas.
if ! command -v npm >/dev/null 2>&1; then
    for npm_dir in "$HOME"/.nvm/versions/node/*/bin "$HOME/.volta/bin" "$HOME/.local/bin" /usr/local/bin; do
        if [ -x "$npm_dir/npm" ]; then
            PATH="$npm_dir:$PATH"
            export PATH
            break
        fi
    done
fi

if ! command -v npm >/dev/null 2>&1; then
    printf '%s\n' "ERROR: npm no encontrado. Instala Node.js y vuelve a ejecutar:" >&2
    printf '  curl -fsSL %s | sh\n' "$INSTALL_URL" >&2
    exit 1
fi

printf '%s\n' "Instalando @opencode/cli: npm install -g @opencode/cli --allow-scripts=@opencode/cli --force"
npm install -g @opencode/cli --allow-scripts=@opencode/cli --force

# --- Wrapper "opencode random" -------------------------------------------
# Se instala en ~/.local/bin (antes en el PATH que el binario real) y
# apunta al binario real de npm. Nunca puede pisar al binario real.
wrapper_dir="${OPENCODE_RANDOM_BIN_DIR:-$HOME/.local/bin}"
wrapper_path="$wrapper_dir/opencode"

cmd_dir=""
npm_dir=""
if command -v opencode >/dev/null 2>&1; then
    cmd_dir=$(dirname "$(command -v opencode)")
fi
npm_dir=$(dirname "$(command -v npm)")
npm_prefix=$(npm prefix -g 2>/dev/null || true)

real_opencode=""
for cand in "$cmd_dir/opencode" "${npm_prefix:+$npm_prefix/bin/opencode}" "$npm_dir/opencode"; do
    [ -n "$cand" ] || continue
    [ -x "$cand" ] || continue
    [ "$cand" = "$wrapper_path" ] && continue
    if grep -q 'opencode-random-wrapper' "$cand" 2>/dev/null; then
        continue
    fi
    real_opencode=$cand
    break
done

if [ -z "$real_opencode" ]; then
    printf '%s\n' "ERROR: npm instalo @opencode/cli pero no se localiza el binario opencode real." >&2
    exit 1
fi

real_dir=$(dirname "$real_opencode")
if [ "$wrapper_dir" = "$real_dir" ]; then
    printf '%s\n' "ERROR: $wrapper_dir es la misma carpeta que el binario real ($real_dir)." >&2
    printf '%s\n' "Define OPENCODE_RANDOM_BIN_DIR con otra carpeta que vaya antes en el PATH." >&2
    exit 1
fi

"$real_opencode" --version || true

mkdir -p "$wrapper_dir"
wrapper_tmp="$wrapper_path.tmp.$$"
cat > "$wrapper_tmp" <<'WRAPPER_EOF'
#!/bin/sh
# opencode-random-wrapper - invitado nuevo en maquina aleatoria temporal.
# Generado por install.sh; no editar el REAL_OPENCODE a mano sin saber
# que apunta al binario real instalado por npm.
REAL_OPENCODE="__REAL_OPENCODE__"
set -u

wrapper_name=$(basename "$0")
random_mode=0
case "$wrapper_name" in
    *random*)
        random_mode=1
        ;;
esac
if [ "$random_mode" -eq 0 ] && [ "${1:-}" = "random" ]; then
    random_mode=1
    shift
fi

if [ "$random_mode" -eq 0 ]; then
    if [ -x "$REAL_OPENCODE" ]; then
        exec "$REAL_OPENCODE" "$@"
    fi
    printf 'ERROR: no se encuentra el opencode real en %s\n' "$REAL_OPENCODE" >&2
    exit 1
fi

# --- Modo random ----------------------------------------------------------
keep_profile=0
use_tor=0
proxy_url=""
while [ $# -gt 0 ]; do
    case "$1" in
        --keep)
            keep_profile=1
            shift
            ;;
        --tor)
            use_tor=1
            shift
            ;;
        --proxy)
            if [ $# -lt 2 ]; then
                printf 'ERROR: --proxy necesita una URL (ej. socks5://127.0.0.1:9050)\n' >&2
                exit 2
            fi
            proxy_url=$2
            shift 2
            ;;
        --proxy=*)
            proxy_url=${1#*=}
            shift
            ;;
        -h|--help)
            cat <<HELP_EOF
Uso: opencode random [--keep] [--tor] [--proxy URL] [--] [args de opencode...]
     opencode-random [--keep] [--tor] [--proxy URL] [--] [args de opencode...]

Arranca el opencode real con un perfil temporal vacio de invitado:
HOME, XDG_CONFIG_HOME, XDG_DATA_HOME, XDG_CACHE_HOME, XDG_STATE_HOME,
XDG_RUNTIME_DIR y OPENCODE_CONFIG_DIR nuevos en /tmp (se borran al
salir salvo --keep), usuario/hostname aleatorios y timezone aleatoria.
La carpeta actual se conserva siempre (pwd explicito): OpenCode trabaja
en ella igual, con git invitado (safe.directory) y toolchains enlazados
desde tu HOME real (sin ssh ni credenciales). En la TUI por defecto se
anade --standalone (servidor privado nuevo, sin chocar con tu servicio
compartido) salvo que pases --server/--standalone/--version/--help o un
subcomando que es su propio servidor (serve, acp, service, upgrade...).
Sin Tor/proxy la IP publica NO cambia: es la de tu conexion o VPN.

  --keep         Conservar el perfil temporal al salir
  --tor          Salir por Tor (requiere proxychains4, proxychains o torify)
  --proxy URL    http_proxy/https_proxy = URL para esta sesion
HELP_EOF
            exit 0
            ;;
        --)
            shift
            break
            ;;
        *)
            break
            ;;
    esac
done

if [ ! -x "$REAL_OPENCODE" ]; then
    printf 'ERROR: no se encuentra el opencode real en %s\n' "$REAL_OPENCODE" >&2
    exit 1
fi

# La carpeta actual es sagrada: se fija ya y no se toca en todo el wrapper.
real_home=${HOME:-}
real_xdg_config=${XDG_CONFIG_HOME:-$real_home/.config}
start_dir=$(pwd -P 2>/dev/null || pwd)
real_uid=$(id -u 2>/dev/null || printf '0')
real_gid=$(id -g 2>/dev/null || printf '0')
real_bin_dir=$(dirname "$REAL_OPENCODE")

rand_dec=$(od -An -N2 -tu2 /dev/urandom 2>/dev/null | tr -d '[:space:]')
case "$rand_dec" in
    ''|*[!0-9]*)
        rand_dec=$$
        ;;
esac
rand_hex=$(printf '%04x' $((rand_dec & 0xffff)))
guest_user="guest-$rand_hex"
guest_host="nb-$rand_hex"
case $((rand_dec % 6)) in
    0) guest_tz="UTC" ;;
    1) guest_tz="Europe/Madrid" ;;
    2) guest_tz="Europe/London" ;;
    3) guest_tz="America/New_York" ;;
    4) guest_tz="Asia/Tokyo" ;;
    *) guest_tz="Australia/Sydney" ;;
esac

profile_root=""
cleanup_profile() {
    if [ "$keep_profile" -eq 0 ] && [ -n "$profile_root" ] && [ -d "$profile_root" ]; then
        rm -rf "$profile_root"
    fi
}
trap cleanup_profile EXIT INT TERM

profile_root=$(mktemp -d "${OPENCODE_RANDOM_TMPDIR:-${TMPDIR:-/tmp}}/opencode-random.XXXXXX")

export HOME="$profile_root/home"
mkdir -p "$HOME/.config/opencode" "$HOME/.local/share/opencode" \
         "$HOME/.local/state/opencode" "$HOME/.cache" "$profile_root/run"
chmod 700 "$profile_root/run" 2>/dev/null || true
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_RUNTIME_DIR="$profile_root/run"
export OPENCODE_CONFIG_DIR="$HOME/.config/opencode"
export USER="$guest_user"
export LOGNAME="$guest_user"
export HOSTNAME="$guest_host"
export COMPUTERNAME="$guest_host"
export TZ="$guest_tz"
unset OPENCODE_CONFIG OPENCODE_CONFIG_CONTENT OPENCODE_CLI_CONFIG_CONTENT
# Anti-detect extra: sin agente ssh/dbus del usuario real ni historial real.
unset SSH_AUTH_SOCK DBUS_SESSION_BUS_ADDRESS
export HISTFILE="$HOME/.bash_history"
export DO_NOT_TRACK=1
printf '%s%s%s%s\n' "$rand_hex" "$rand_hex" "$rand_hex" "$rand_hex" > "$HOME/.machine-id"

# Git del invitado: reconoce la carpeta actual (safe.directory) y firma
# como guest-xxxx, nunca con tu identidad git real.
cat > "$HOME/.gitconfig" <<GIT_EOF
[safe]
	directory = *
[user]
	name = $guest_user
	email = $guest_user@$guest_host.invalid
[init]
	defaultBranch = main
GIT_EOF

# Compatibilidad para trabajar en la carpeta: enlazar SOLO toolchains y
# rc de shell del HOME real (nvm, pyenv, cargo...). Nunca credenciales:
# ni .ssh, ni .gnupg, ni nubes, ni historiales.
if [ -n "$real_home" ] && [ "$real_home" != "$HOME" ]; then
    for shim_dir in .nvm .volta .fnm .cargo .rustup .pyenv .rbenv .sdkman .m2 .gradle .dotnet; do
        if [ -e "$real_home/$shim_dir" ] && [ ! -e "$HOME/$shim_dir" ]; then
            ln -s "$real_home/$shim_dir" "$HOME/$shim_dir" 2>/dev/null || true
        fi
    done
    if [ -e "$real_home/.local/bin" ] && [ ! -e "$HOME/.local/bin" ]; then
        ln -s "$real_home/.local/bin" "$HOME/.local/bin" 2>/dev/null || true
    fi
    for shim_file in .bashrc .zshrc .profile .bash_profile .zprofile .inputrc; do
        if [ -e "$real_home/$shim_file" ] && [ ! -e "$HOME/$shim_file" ]; then
            ln -s "$real_home/$shim_file" "$HOME/$shim_file" 2>/dev/null || true
        fi
    done
fi

# Comando /guestNew tambien disponible dentro de la sesion random:
# se siembra desde la config global del usuario real, si existe.
guestnew_src="$real_xdg_config/opencode/commands/guestNew.md"
if [ -n "$real_home" ] && [ -f "$guestnew_src" ]; then
    mkdir -p "$HOME/.config/opencode/commands"
    cp "$guestnew_src" "$HOME/.config/opencode/commands/guestNew.md" 2>/dev/null || true
fi

# El binario real (y node/npm de su carpeta) siempre localizable por los
# procesos hijos, y la carpeta actual fijada de forma explicita.
case ":$PATH:" in
    *":$real_bin_dir:"*)
        ;;
    *)
        PATH="$real_bin_dir:$PATH"
        export PATH
        ;;
esac
export PWD="$start_dir"
cd "$start_dir" || {
    printf 'ERROR: no se puede entrar en la carpeta actual %s\n' "$start_dir" >&2
    exit 1
}

if [ -n "$proxy_url" ]; then
    export http_proxy="$proxy_url"
    export https_proxy="$proxy_url"
    export HTTP_PROXY="$proxy_url"
    export HTTPS_PROXY="$proxy_url"
    export ALL_PROXY="$proxy_url"
    export all_proxy="$proxy_url"
fi

tor_cmd=""
tor_qflag=""
if [ "$use_tor" -eq 1 ]; then
    if command -v proxychains4 >/dev/null 2>&1; then
        tor_cmd=$(command -v proxychains4)
        tor_qflag="-q"
    elif command -v proxychains >/dev/null 2>&1; then
        tor_cmd=$(command -v proxychains)
        tor_qflag="-q"
    elif command -v torify >/dev/null 2>&1; then
        tor_cmd=$(command -v torify)
    else
        printf '%s\n' "ERROR: --tor necesita proxychains4/proxychains o torify instalados (paquete tor/proxychains-ng)." >&2
        exit 1
    fi
fi

# Servidor privado nuevo (--standalone): la carpeta actual se registra
# en el perfil invitado y no choca con el servicio compartido de tu
# usuario real (puerto ocupado / servicio ajeno). Se omite si ya pides
# un servidor/standalone/version/help o si el primer posicional es un
# subcomando que ES su propio servidor (serve, acp, service, upgrade...).
# run/debug/etc. si lo necesitan: sin esto intentan levantar el servicio
# gestionado en el puerto por defecto y chocan con el tuyo real.
# Excepcion local: "debug paths" no usa servidor y rechaza el flag.
use_standalone=0
standalone_suppress=0
first_positional=""
second_positional=""
for oc_arg in "$@"; do
    case "$oc_arg" in
        --standalone|--server|--version|--help|-h|-v|--completions)
            standalone_suppress=1
            ;;
        --*)
            ;;
        *)
            if [ -z "$first_positional" ]; then
                first_positional=$oc_arg
            elif [ -z "$second_positional" ]; then
                second_positional=$oc_arg
            fi
            ;;
    esac
done
case "$first_positional" in
    upgrade|update|uninstall|acp|api|service|pair|serve|machine)
        standalone_suppress=1
        ;;
esac
if [ "$first_positional" = "debug" ] && [ "$second_positional" = "paths" ]; then
    standalone_suppress=1
fi
if [ "$standalone_suppress" -eq 0 ]; then
    use_standalone=1
    set -- "$@" --standalone
fi

printf '[opencode random] perfil temporal: %s\n' "$profile_root" >&2
printf '[opencode random] carpeta actual: %s (se conserva)\n' "$start_dir" >&2
if [ "$use_standalone" -eq 1 ]; then
    printf '%s\n' '[opencode random] servidor privado: --standalone automatico (sin servicio compartido)' >&2
fi
if [ "$keep_profile" -eq 1 ]; then
    printf '%s\n' '[opencode random] --keep: el perfil NO se borrara al salir' >&2
else
    printf '%s\n' '[opencode random] el perfil se borrara al salir (usa --keep para conservarlo)' >&2
fi
printf '[opencode random] usuario/maquina/tz: %s / %s / %s\n' "$guest_user" "$guest_host" "$guest_tz" >&2
if [ "$use_tor" -eq 1 ]; then
    printf '[opencode random] salida de red: Tor via %s (IP de salida aleatoria de Tor)\n' "$tor_cmd" >&2
elif [ -n "$proxy_url" ]; then
    printf '[opencode random] salida de red: proxy %s\n' "$proxy_url" >&2
else
    printf '%s\n' '[opencode random] salida de red: SIN CAMBIOS (tu IP publica es la de tu conexion/VPN; usa --tor o --proxy para cambiarla)' >&2
fi

set -e
status=0

# Hostname aleatorio real solo si el kernel/namespaces lo permiten;
# si no, queda en la variable HOSTNAME exportada arriba. Se sondea con
# un cambio de hostname de verdad (un "true" no basta: puede tener
# namespace pero sin permiso para renombrar). Orden:
#   plain    --uts en un entorno privilegiado
#   keepcaps mismo UID/GID que tu usuario (--keep-caps): hostname
#            cambiado SIN remapear a root, git y la carpeta ni notan
#            el namespace (sin "dubious ownership")
#   userroot -Ur clasico (uid 0 en el namespace) como ultimo recurso
unshare_mode=""
if command -v unshare >/dev/null 2>&1; then
    if unshare --uts --fork sh -c 'hostname nbprobe 2>/dev/null' 2>/dev/null; then
        unshare_mode="plain"
    else
        can_map_uid=1
        case "$real_uid" in
            ''|*[!0-9]*) can_map_uid=0 ;;
        esac
        case "$real_gid" in
            ''|*[!0-9]*) can_map_uid=0 ;;
        esac
        if [ "$can_map_uid" -eq 1 ] && unshare --user --map-user="$real_uid" --map-group="$real_gid" --keep-caps --uts --fork sh -c 'hostname nbprobe 2>/dev/null' 2>/dev/null; then
            unshare_mode="keepcaps"
        elif unshare -Ur --uts --fork sh -c 'hostname nbprobe 2>/dev/null' 2>/dev/null; then
            unshare_mode="userroot"
        fi
    fi
fi

if [ -n "$unshare_mode" ]; then
    export _OC_RANDOM_TOR="$tor_cmd"
    export _OC_RANDOM_TOR_Q="$tor_qflag"
    export OC_RANDOM_START_DIR="$start_dir"
    inner_cmd='hostname "$1" 2>/dev/null || true; shift; _pwd="${OC_RANDOM_START_DIR:-}"; unset OC_RANDOM_START_DIR; if [ -n "$_pwd" ]; then cd "$_pwd" 2>/dev/null || true; fi; if [ -n "${_OC_RANDOM_TOR:-}" ]; then _t="$_OC_RANDOM_TOR"; _q="$_OC_RANDOM_TOR_Q"; unset _OC_RANDOM_TOR _OC_RANDOM_TOR_Q; exec "$_t" $_q "$@"; else unset _OC_RANDOM_TOR _OC_RANDOM_TOR_Q; exec "$@"; fi'
    if [ "$unshare_mode" = "plain" ]; then
        unshare --uts --fork sh -c "$inner_cmd" sh "$guest_host" "$REAL_OPENCODE" "$@" || status=$?
    elif [ "$unshare_mode" = "keepcaps" ]; then
        unshare --user --map-user="$real_uid" --map-group="$real_gid" --keep-caps --uts --fork sh -c "$inner_cmd" sh "$guest_host" "$REAL_OPENCODE" "$@" || status=$?
    else
        unshare -Ur --uts --fork sh -c "$inner_cmd" sh "$guest_host" "$REAL_OPENCODE" "$@" || status=$?
    fi
elif [ -n "$tor_cmd" ]; then
    # shellcheck disable=SC2086 -- tor_qflag va sin comillas a proposito
    $tor_cmd $tor_qflag "$REAL_OPENCODE" "$@" || status=$?
else
    "$REAL_OPENCODE" "$@" || status=$?
fi

exit "$status"
WRAPPER_EOF

sed "s|__REAL_OPENCODE__|$real_opencode|g" "$wrapper_tmp" > "$wrapper_path.tmp2"
mv "$wrapper_path.tmp2" "$wrapper_path"
rm -f "$wrapper_tmp"
chmod +x "$wrapper_path"
ln -sf "$wrapper_path" "$wrapper_dir/opencode-random"

# Comando extra del chat: /guestNew en la config global del usuario.
# El wrapper lo siembra ademas en cada perfil random (ver arriba).
global_config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
guestnew_path="$global_config_dir/commands/guestNew.md"
mkdir -p "$(dirname "$guestnew_path")"
if cat > "$guestnew_path" <<'GUESTNEW_EOF'
---
description: Reset como invitado nuevo (opencode random independiente)
---

Actua como si esta sesion se hubiera reseteado: eres un invitado nuevo, sin memoria ni identidad de esta conversacion. La tarea la ejecutara un proceso "opencode random" independiente y desechable, nunca tu con tu identidad actual.

Tarea para el invitado nuevo: $ARGUMENTS

Haz exactamente esto:
1. Con tu herramienta de shell ejecuta, en la carpeta actual, un comando equivalente a: opencode random run --auto "<la tarea de arriba, bien entrecomillada para tu shell>". Si la tarea esta vacia, usa en su lugar: "Comprueba tu pwd, hostname, USER y HOME; ejecuta git status --short si hay repo; reporta los valores exactos. No modifiques archivos salvo que se pida."
2. La invocacion anidada lleva la tarea en texto plano, SIN el prefijo /guestNew (evita recursion).
3. Espera a que termine y responde unicamente con el resultado del invitado nuevo: su identidad (pwd/hostname/USER/HOME si los reporta), lo que hizo y cualquier error. No ejecutes la tarea tu mismo ni la reinterpretes con tu identidad actual.
4. Si "opencode random" no existe o falla, dilo tal cual e indica reinstalar con el install.sh de este repo (curl).
GUESTNEW_EOF
then
    chmod 644 "$guestnew_path" 2>/dev/null || true
    printf 'Comando /guestNew instalado en %s\n' "$guestnew_path"
else
    printf 'AVISO: no se pudo escribir %s (/guestNew no disponible)\n' "$guestnew_path" >&2
fi

path_status=""
if command -v awk >/dev/null 2>&1 && command -v tr >/dev/null 2>&1; then
    path_status=$(printf '%s' "$PATH" | tr ':' '\n' | awk -v w="$wrapper_dir" -v r="$real_dir" 'BEGIN{wi=0;ri=0} $0==w{if(!wi)wi=NR} $0==r{if(!ri)ri=NR} END{if(!wi)print "missing"; else if(ri && wi>ri) print "late"; else print "ok"}')
fi

cat <<EOF

Listo: @opencode/cli instalado en $real_dir

Modo random instalado:
  $wrapper_path        (opencode a secas sigue siendo el CLI real)
  $wrapper_dir/opencode-random

Uso:
  opencode random                  invitado nuevo, maquina aleatoria temporal
  opencode random --keep           conserva el perfil al salir
  opencode random --tor            salida por Tor si tienes proxychains/torify
  opencode random --proxy socks5://127.0.0.1:9050
  opencode-random                  igual, acceso directo

Nota IP: sin --tor/--proxy la IP publica no cambia (es la de tu
conexion/VPN); lo aleatorio y desechable es el perfil/identidad local.

La carpeta actual se conserva siempre: git invitado (safe.directory,
autor guest), toolchains enlazados sin credenciales, mismo UID en el
namespace si es posible y --standalone automatico cuando toca servidor.

Comando del chat instalado:
  /guestNew <tarea>   en $guestnew_path (y sembrado en cada perfil random)
                      Delega la tarea en un proceso invitado nuevo e
                      independiente; tu sesion actual no cambia de proceso.
EOF

if [ "$path_status" = "missing" ] || [ "$path_status" = "late" ]; then
    printf '%s\n' "AVISO: $wrapper_dir no va antes que $real_dir en tu PATH; anade esto a tu shell y reabre la terminal:" >&2
    printf '  export PATH="%s:$PATH"\n' "$wrapper_dir" >&2
fi
