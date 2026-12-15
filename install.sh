#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

echo "==> Dependências do sistema (apt)"
if command -v apt-get >/dev/null 2>&1; then
	pkgs=()
	command -v curl   >/dev/null 2>&1 || pkgs+=(curl)
	command -v jq     >/dev/null 2>&1 || pkgs+=(jq)
	command -v ffmpeg >/dev/null 2>&1 || pkgs+=(ffmpeg)
	if ((${#pkgs[@]})); then
		sudo apt-get update
		sudo apt-get install -y "${pkgs[@]}"
	else
		echo "curl, jq e ffmpeg já estão instalados."
	fi
else
	echo "apt-get não encontrado — instale manualmente: curl, jq, ffmpeg"
fi

echo "==> yt-dlp atual em ~/.local/bin (o do apt fica velho e para de funcionar)"
mkdir -p "$HOME/.local/bin"
curl -fL https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp \
	-o "$HOME/.local/bin/yt-dlp.new"
chmod +x "$HOME/.local/bin/yt-dlp.new"
mv "$HOME/.local/bin/yt-dlp.new" "$HOME/.local/bin/yt-dlp"
hash -r || true
echo "yt-dlp: $(command -v yt-dlp) ($(yt-dlp --version 2>/dev/null))"
if [[ "$(command -v yt-dlp)" == /usr/bin/* ]]; then
	echo "AVISO: o yt-dlp do sistema (/usr/bin) está na frente no PATH."
	echo "Garanta ~/.local/bin antes de /usr/bin no PATH, ou remova o pacote yt-dlp do sistema."
fi

echo "==> Arquivos do projeto"
mkdir -p data
if [[ ! -f .env ]]; then
	cp .env.example .env
	chmod 600 .env
	echo "Criado .env a partir do exemplo — edite e cole o BOT_TOKEN (nunca compartilhe!)."
else
	echo ".env já existe, mantido."
fi
chmod +x bot.sh install.sh

echo
echo "Próximos passos:"
echo "  1) Edite o .env e cole o BOT_TOKEN novo do BotFather"
echo "  2) ./bot.sh --check"
echo "  3) ./bot.sh        (deixe rodando; Ctrl+C para parar)"
echo "  4) No Telegram, abra o bot e mande /start e depois um link do YouTube"
