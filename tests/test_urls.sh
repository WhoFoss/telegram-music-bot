#!/usr/bin/env bash
set -uo pipefail

cd "$(dirname -- "$0")/.."
DATA_DIR="$(mktemp -d)"
source ./bot.sh

fail=0
check() {
	local desc="$1" esperado="$2"; shift 2
	"$@" >/dev/null 2>&1
	local rc=$?
	if [[ "$rc" == "$esperado" ]]; then
		echo "ok   - $desc"
	else
		echo "FALHA - $desc (rc=$rc, esperado=$esperado)"
		fail=1
	fi
}

check "youtu.be é YouTube"        0 is_youtube_url "https://youtu.be/dQw4w9WgXcQ"
check "watch é YouTube"          0 is_youtube_url "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
check "music.youtube é YouTube"  0 is_youtube_url "https://music.youtube.com/watch?v=abc"
check "shorts é YouTube"         0 is_youtube_url "https://youtube.com/shorts/abc123"
check "vimeo não é"              1 is_youtube_url "https://vimeo.com/12345"
check "dominio falso não é"      1 is_youtube_url "https://fake-youtube.com/watch?v=x"
check "sem scheme não é"         1 is_youtube_url "youtube.com/watch?v=x"

check "youtube continua suportado" 0 is_supported_url "https://youtu.be/dQw4w9WgXcQ"
check "soundcloud é suportado"     0 is_supported_url "https://soundcloud.com/artist/track"
check "tiktok é suportado"         0 is_supported_url "https://www.tiktok.com/@user/video/123"
check "vm.tiktok é suportado"      0 is_supported_url "https://vm.tiktok.com/abc123/"
check "instagram é suportado"      0 is_supported_url "https://www.instagram.com/reel/xyz/"
check "x.com é suportado"          0 is_supported_url "https://x.com/user/status/123"
check "vimeo é suportado"          0 is_supported_url "https://vimeo.com/123456789"
check "example não é suportado"    1 is_supported_url "https://example.com/video"
check "dominio falso não é suprtd" 1 is_supported_url "https://fake-soundcloud.com/track"

out=$(extract_urls 'oi! baixa https://youtu.be/abc123, e https://youtube.com/watch?v=xyz.')
grep -qx 'https://youtu.be/abc123' <<<"$out"            && echo "ok   - extrai 1º link sem a vírgula"   || { echo "FALHA - extração 1: $out"; fail=1; }
grep -qx 'https://youtube.com/watch?v=xyz' <<<"$out"    && echo "ok   - extrai 2º link sem o ponto"     || { echo "FALHA - extração 2: $out"; fail=1; }

out=$(extract_urls 'mensagem qualquer sem link')
[[ -z "$out" ]] && echo "ok   - sem link => saída vazia" || { echo "FALHA - sem link: $out"; fail=1; }

check "playlist explicita é playlist"        0 is_playlist_url "https://youtube.com/playlist?list=PLabc"
check "watch com list=RD é vídeo único"      1 is_playlist_url "https://youtube.com/watch?v=abc&list=RDxyz"
check "watch sem list é vídeo único"         1 is_playlist_url "https://youtube.com/watch?v=abc"
check "youtu.be com list é vídeo único"      1 is_playlist_url "https://youtu.be/abc?list=PLxyz"
check "music watch com list=OLAK é vídeo"    1 is_playlist_url "https://music.youtube.com/watch?v=abc&list=OLAK123"

ALLOWED_CHAT_IDS=""
check "allowlist vazia libera"            0 is_allowed_chat "123"
ALLOWED_CHAT_IDS="111,222"
check "allowlist libera quem está nela"   0 is_allowed_chat "222"
check "allowlist bloqueia quem não está"  1 is_allowed_chat "333"

ALLOWED_CHAT_IDS=""
calls=()
kb_text=""
edit_markup=""
download_and_send() { calls+=("$3/$4 $5 $7"); }
tg_send_message() { :; }
tg_send_keyboard() { kb_text="$2"; }
tg_answer_callback() { :; }
tg_edit_message() { edit_markup="$4"; }
tg_send_chat_action() { :; }
handle_message 123 "https://youtu.be/abc123 https://youtu.be/abc123" 999
[[ "${calls[*]}" == "" && "$kb_text" == "Recebi 2 links. O que baixar?" ]] && echo "ok   - link recebido mostra botoes audio/video" || { echo "FALHA - teclado: $kb_text"; fail=1; }
handle_callback "cb1" "audio:999" 123 555
[[ "${calls[*]}" == "" && -f "$DATA_DIR/jobs/999/entries.txt" ]] && echo "ok   - botao audio enfileira sem baixar na hora" || { echo "FALHA - fila audio: ${calls[*]}"; fail=1; }
run_batch 999
[[ "${calls[*]}" == "1/2 audio 0 2/2 audio 0" ]] && echo "ok   - worker baixa audio 1/2 2/2" || { echo "FALHA - worker audio: ${calls[*]}"; fail=1; }

COOKIES_FILE="$DATA_DIR/cookies.txt"
printf 'x\n' > "$COOKIES_FILE"
yt-dlp() { printf '%s\n' "$*" >> "$DATA_DIR/ytdlp-args.txt"; printf 'https://youtu.be/abc123\n'; }
expand_url "https://youtube.com/playlist?list=PLtest" >/dev/null
grep -qF -- "--cookies $COOKIES_FILE" "$DATA_DIR/ytdlp-args.txt" && echo "ok   - cookies opcionais vao pro yt-dlp" || { echo "FALHA - cookies: $(cat "$DATA_DIR/ytdlp-args.txt" 2>/dev/null)"; fail=1; }
COOKIES_FILE=""

yt-dlp() { printf '%s' '{"formats":[{"ext":"mp4","vcodec":"avc1.640020","acodec":"none","height":1080,"filesize":20000000},{"ext":"mp4","vcodec":"avc1.4D401F","acodec":"none","height":720,"filesize":10000000},{"ext":"m4a","vcodec":"none","acodec":"mp4a.40.2","filesize":3000000}]}'; }
calls=()
handle_message 123 "https://youtu.be/abc123 https://youtu.be/xyz999" 1000
handle_callback "cb2" "video:1000" 123 556
[[ "${calls[*]}" == "" && "$edit_markup" == '{"inline_keyboard":'* && "$edit_markup" == *"1080p (21 MB)"* && "$edit_markup" == *"720p (12 MB)"* ]] && echo "ok   - botao video mostra qualidades com tamanho" || { echo "FALHA - qualidades: $edit_markup"; fail=1; }
handle_callback "cb3" "vq:720:1000" 123 556
[[ "${calls[*]}" == "" && "$(cat "$DATA_DIR/jobs/1000/height")" == "720" ]] && echo "ok   - escolher 720p enfileira com altura" || { echo "FALHA - fila video: ${calls[*]}"; fail=1; }
run_batch 1000
[[ "${calls[*]}" == "1/2 video 720 2/2 video 720" ]] && echo "ok   - worker baixa video 720p 1/2 2/2" || { echo "FALHA - worker video: ${calls[*]}"; fail=1; }

calls=()
handle_message 123 "https://youtu.be/abc123" 1001
handle_callback "cb4" "audio:1001" 123 557
touch "$DATA_DIR/jobs/1001/cancel"
run_batch 1001
[[ "${calls[*]}" == "" ]] && echo "ok   - cancelar antes do worker nao baixa nada" || { echo "FALHA - cancel: ${calls[*]}"; fail=1; }

source ./bot.sh
ALLOWED_CHAT_IDS=""
cache_store audio "https://youtu.be/abc123" "FID1" "Titulo Um" "Artista Um" "200"
got=$(cache_get audio "https://youtu.be/abc123")
[[ "$got" == $'FID1\tTitulo Um\tArtista Um\t200' ]] && echo "ok   - cache grava e le file_id" || { echo "FALHA - cache get: $got"; fail=1; }
cache_store audio "https://youtu.be/abc123" "FID2" "Titulo Um" "Artista Um" "200"
[[ $(wc -l < "$CACHE_FILE") -eq 1 && $(cache_get audio "https://youtu.be/abc123") == $'FID2\tTitulo Um\tArtista Um\t200' ]] && echo "ok   - cache substitui a mesma chave" || { echo "FALHA - cache replace"; fail=1; }
hit_calls=()
yt-dlp() { hit_calls+=("yt-dlp"); return 99; }
tg_send_audio_by_id() { hit_calls+=("audio_by_id:$2"); }
tg_send_message() { :; }
tg_send_chat_action() { :; }
tg_send_keyboard() { :; }
tg_edit_message() { :; }
tg_answer_callback() { :; }
handle_message 123 "https://youtu.be/abc123" 2000
handle_callback "cb9" "audio:2000" 123 558
run_batch 2000
[[ "${hit_calls[*]}" == "audio_by_id:FID2" ]] && echo "ok   - cache reenvia sem baixar de novo" || { echo "FALHA - cache hit: ${hit_calls[*]}"; fail=1; }

exit "$fail"
