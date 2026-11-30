#!/bin/bash
# Executado a partir do comando SSH, não do diretório gravável pelo usuário remoto.
set -euo pipefail
source_dir="$1"
shift
case "$source_dir" in
  /tmp/host-status-deploy.[a-zA-Z0-9]*) ;;
  *) echo "diretório de origem inválido" >&2; exit 1 ;;
esac
if [ "$#" -ne 4 ]; then
  echo "faltam somas de verificação" >&2
  exit 1
fi
umask 077
private_dir="$(mktemp -d /tmp/host-status-root.XXXXXXXXXX)"
cleanup() {
  rm -f "$private_dir/host-status" "$private_dir/config.json" "$private_dir/install-linux.sh" "$private_dir/host-status.service"
  rmdir "$private_dir"
}
trap cleanup EXIT
for file in host-status config.json install-linux.sh host-status.service; do
  expected="$1"
  shift
  if [[ ! "$expected" =~ ^[a-f0-9]{64}$ ]]; then
    echo "soma inválida para $file" >&2
    exit 1
  fi
  install -m 0600 "$source_dir/$file" "$private_dir/$file"
  actual="$(sha256sum "$private_dir/$file")"
  actual="${actual%% *}"
  if [ "$actual" != "$expected" ]; then
    echo "integridade inválida: $file; instalação cancelada" >&2
    exit 1
  fi
done
chmod 0755 "$private_dir/host-status"
bash "$private_dir/install-linux.sh"
