#!/usr/bin/env bash
# Assistente para preparar o instalador SSH; não salva dados do host no projeto.
set -euo pipefail

if [ ! -t 0 ]; then
  echo "Execute make deploy em um terminal interativo." >&2
  exit 1
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
echo "Deploy do host-status (Linux com systemd)"
echo "A instalação reinicia o serviço e pode alterar o firewall ou desativar o painel antigo."
echo
echo "Como você quer acessar a máquina?"
echo "  1) Alias do SSH já configurado"
echo "  2) Informar usuário, endereço, porta e chave"
read -r -p "Escolha [1]: " method
method="${method:-1}"
case "$method" in
  1)
    read -r -p "Alias SSH: " dest
    ;;
  2)
    read -r -p "Endereço ou IP: " address
    read -r -p "Usuário SSH: " user
    if [ -z "$address" ] || [ -z "$user" ]; then
      echo "Endereço e usuário são obrigatórios." >&2
      exit 1
    fi
    dest="$user@$address"
    ;;
  *)
    echo "Escolha inválida." >&2
    exit 1
    ;;
esac
if [ -z "$dest" ] || [[ "$dest" = -* ]] || [[ "$dest" =~ [[:space:]] ]]; then
  echo "Destino SSH inválido." >&2
  exit 1
fi

ssh_options=()
deploy_options=()
if [ "$method" = 2 ]; then
  read -r -p "Porta SSH [22]: " port
  port="${port:-22}"
  if [[ ! "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    echo "Porta SSH inválida." >&2
    exit 1
  fi
  ssh_options+=(-p "$port")
  deploy_options+=(--port "$port")
  read -r -p "Caminho da chave SSH [padrão do SSH]: " identity
  if [ -n "$identity" ]; then
    if [ ! -f "$identity" ]; then
      echo "Chave não encontrada: $identity" >&2
      exit 1
    fi
    ssh_options+=(-i "$identity")
    deploy_options+=(--identity "$identity")
  fi
fi

echo "Verificando acesso SSH e arquitetura..."
machine="$(ssh "${ssh_options[@]}" "$dest" 'uname -sm')"
case "$machine" in
  "Linux x86_64") target=x86_64-unknown-linux-musl ;;
  "Linux aarch64"|"Linux arm64") target=aarch64-unknown-linux-musl ;;
  *) echo "Sistema ou arquitetura não suportado: $machine" >&2; exit 1 ;;
esac
binary="$repo/target/$target/release/host-status"
echo "O deploy usa um binário compilado para $target."
read -r -p "Compilar a versão atual agora? [S/n] " build
if [[ -z "$build" || "$build" =~ ^[sS]$ ]]; then
  if ! command -v mise >/dev/null 2>&1; then
    echo "mise não encontrado; instale os pré-requisitos descritos no README." >&2
    exit 1
  fi
  (cd "$repo" && mise exec -- cargo zigbuild --locked --release --target "$target")
elif [[ "$build" =~ ^[nN]$ ]] && [ -f "$binary" ]; then
  echo "Usando binário existente: ele pode não corresponder ao código atual." >&2
else
  echo "Cancelado: não há binário existente ou a resposta é inválida." >&2
  exit 1
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/host-status-wizard.XXXXXXXXXX")"
trap 'rm -f "$tmpdir/config.json"; rmdir "$tmpdir" 2>/dev/null || true' EXIT
echo
echo "Qual configuração deseja usar?"
echo "  1) Manter a configuração existente no host"
echo "  2) Criar configuração básica (painel acessível só pelo próprio host)"
echo "  3) Informar o caminho de um arquivo JSON"
read -r -p "Escolha [1]: " config_choice
config_choice="${config_choice:-1}"
case "$config_choice" in
  1)
    if ! ssh "${ssh_options[@]}" "$dest" 'cat /etc/host-status/config.json' > "$tmpdir/config.json"; then
      echo "Não consegui ler a configuração existente; para primeira instalação escolha a opção 2 ou 3." >&2
      exit 1
    fi
    config="$tmpdir/config.json"
    ;;
  2)
    printf '{"bind":["127.0.0.1:8787"]}\n' > "$tmpdir/config.json"
    config="$tmpdir/config.json"
    ;;
  3)
    read -r -p "Caminho do arquivo JSON: " config
    if [ ! -f "$config" ]; then
      echo "Arquivo não encontrado: $config" >&2
      exit 1
    fi
    ;;
  *)
    echo "Escolha inválida." >&2
    exit 1
    ;;
esac
echo
echo "Como obter acesso root no destino?"
echo "  1) Automático  2) sudo  3) su  4) doas  5) pkexec"
read -r -p "Escolha [1]: " root_choice
case "${root_choice:-1}" in
  1) root_method=auto ;;
  2) root_method=sudo ;;
  3) root_method=su ;;
  4) root_method=doas ;;
  5) root_method=pkexec ;;
  *) echo "Escolha inválida." >&2; exit 1 ;;
esac

echo
echo "Destino: $dest | sistema: $machine | acesso root: $root_method"
echo "O arquivo de configuração selecionado será instalado no destino."
bash "$repo/deploy/ssh-linux.sh" "$dest" --config "$config" --binary "$binary" --root "$root_method" "${deploy_options[@]}"
