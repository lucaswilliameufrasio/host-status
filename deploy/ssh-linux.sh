#!/usr/bin/env bash
# Envia os arquivos e executa o instalador Linux em um host SSH.
set -euo pipefail

usage() {
  cat <<'EOF'
Uso: bash deploy/ssh-linux.sh DESTINO --config ARQUIVO [opções]
  DESTINO              alias SSH ou usuario@host
  --config ARQUIVO     configuração específica do host
  --port PORTA         porta SSH (padrão: configuração SSH)
  --identity ARQUIVO   chave SSH (padrão: configuração SSH)
  --binary ARQUIVO     binário Linux já compilado (padrão: detecta arquitetura)
  --root METODO        auto, sudo, doas, su ou pkexec (padrão: auto)

O instalador substitui configuração e unit, pode alterar firewall e desativar
o painel antigo. Requer um terminal para autenticação interativa.
EOF
}

dest=""
config=""
port=""
identity=""
binary=""
root_method=auto
while [ "$#" -gt 0 ]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    --config|--port|--identity|--binary|--root)
      if [ "$#" -lt 2 ]; then
        echo "falta valor para $1" >&2
        exit 2
      fi
      case "$1" in
        --config) config="$2" ;;
        --port) port="$2" ;;
        --identity) identity="$2" ;;
        --binary) binary="$2" ;;
        --root) root_method="$2" ;;
      esac
      shift 2
      ;;
    -*)
      echo "opção desconhecida: $1" >&2
      exit 2
      ;;
    *)
      if [ -n "$dest" ]; then
        echo "informe apenas um destino" >&2
        exit 2
      fi
      dest="$1"
      shift
      ;;
  esac
done

if [ -z "$dest" ] || [ -z "$config" ]; then
  usage >&2
  exit 2
fi
if [[ "$dest" = -* ]] || [[ "$dest" =~ [[:space:]] ]]; then
  echo "destino SSH inválido" >&2
  exit 2
fi
if [ -n "$port" ] && { [[ ! "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; }; then
  echo "porta SSH inválida" >&2
  exit 2
fi
case "$root_method" in
  auto|sudo|doas|su|pkexec) ;;
  *) echo "método root inválido" >&2; exit 2 ;;
esac
if [ ! -f "$config" ]; then
  echo "configuração não encontrada: $config" >&2
  exit 1
fi
if [ -n "$identity" ] && [ ! -f "$identity" ]; then
  echo "chave SSH não encontrada: $identity" >&2
  exit 1
fi
if [ ! -t 0 ]; then
  echo "execute em um terminal interativo para autenticar no SSH e obter root" >&2
  exit 1
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
ssh_options=()
scp_options=()
if [ -n "$port" ]; then
  ssh_options+=(-p "$port")
  scp_options+=(-P "$port")
fi
if [ -n "$identity" ]; then
  ssh_options+=(-i "$identity")
  scp_options+=(-i "$identity")
fi

if [ -z "$binary" ]; then
  machine="$(ssh "${ssh_options[@]}" "$dest" 'uname -sm')"
  case "$machine" in
    "Linux x86_64") target=x86_64-unknown-linux-musl ;;
    "Linux aarch64"|"Linux arm64") target=aarch64-unknown-linux-musl ;;
    *) echo "sistema ou arquitetura não suportado: $machine" >&2; exit 1 ;;
  esac
  binary="$repo/target/$target/release/host-status"
fi
if [ ! -f "$binary" ]; then
  echo "binário não encontrado: $binary; compile o alvo ou informe --binary" >&2
  exit 1
fi

echo "Destino: $dest. O instalador substituirá configuração/unit e poderá alterar firewall e serviços antigos." >&2
printf 'Continuar? [s/N] ' >&2
read -r answer
if [[ ! "$answer" =~ ^[sS]$ ]]; then
  echo "cancelado; nenhum arquivo foi transferido" >&2
  exit 1
fi

remote_dir="$(ssh "${ssh_options[@]}" "$dest" 'mktemp -d /tmp/host-status-deploy.XXXXXXXXXX')"
if [[ ! "$remote_dir" =~ ^/tmp/host-status-deploy\.[A-Za-z0-9]+$ ]]; then
  echo "pasta temporária inesperada no host remoto" >&2
  exit 1
fi
scp "${scp_options[@]}" "$binary" "$dest:$remote_dir/host-status"
scp "${scp_options[@]}" "$config" "$dest:$remote_dir/config.json"
scp "${scp_options[@]}" "$repo/deploy/install-linux.sh" "$repo/deploy/host-status.service" "$dest:$remote_dir/"
echo "Arquivos mantidos em $remote_dir no host remoto." >&2
hashes=()
for file in "$binary" "$config" "$repo/deploy/install-linux.sh" "$repo/deploy/host-status.service"; do
  hash="$(sha256sum "$file")"
  hashes+=("${hash%% *}")
done
payload="$(base64 < "$repo/deploy/privileged-install.sh" | tr -d '\n')"
printf -v runner 'payload=%q\nmethod=%q\ndir=%q\n' "$payload" "$root_method" "$remote_dir"
printf -v hash_args '%q ' "${hashes[@]}"
runner+="$(cat <<EOF
body="\$(printf %s "\$payload" | base64 -d)"
set -- "\$dir" $hash_args
if [ "\$(id -u)" -eq 0 ]; then exec /bin/bash -c "\$body" -- "\$@"; fi
if [ "\$method" = auto ]; then
  for candidate in sudo doas su pkexec; do
    if command -v "\$candidate" >/dev/null 2>&1; then method="\$candidate"; break; fi
  done
fi
if [ "\$method" = auto ] || ! command -v "\$method" >/dev/null 2>&1; then
  echo "método root indisponível" >&2; exit 1
fi
if [ "\$method" = su ]; then
  printf -v root_command '%q ' /bin/bash -c "\$body" -- "\$@"
  exec su -s /bin/bash - -c "\$root_command"
fi
exec "\$method" /bin/bash -c "\$body" -- "\$@"
EOF
)"
runner64="$(printf '%s' "$runner" | base64 | tr -d '\n')"
ssh -t "${ssh_options[@]}" "$dest" "sh -c 'exec /bin/bash -c \"\$(printf %s $runner64 | base64 -d)\"'"
