#!/usr/bin/env bash

set -uo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DATA_DIR="${DATA_DIR:-$PROJECT_DIR/data}"
OFFSET_FILE="$DATA_DIR/offset"
CACHE_FILE="$DATA_DIR/cache.tsv"
COOKIE_ARGS=()

BOT_TOKEN="${BOT_TOKEN:-}"
COOKIES_FILE="${COOKIES_FILE:-}"
ALLOWED_CHAT_IDS="${ALLOWED_CHAT_IDS:-}"
MAX_PLAYLIST_ITEMS="${MAX_PLAYLIST_ITEMS:-10}"
OPUS_BITRATE="${OPUS_BITRATE:-0}"
MAX_OUTPUT_MB="${MAX_OUTPUT_MB:-48}"
POLL_TIMEOUT="${POLL_TIMEOUT:-30}"
OFFSET=0
LAST_STATUS_TEXT=""

apply_defaults() {
	BOT_TOKEN="${BOT_TOKEN:-}"
	COOKIES_FILE="${COOKIES_FILE:-}"
	ALLOWED_CHAT_IDS="${ALLOWED_CHAT_IDS:-}"
	MAX_PLAYLIST_ITEMS="${MAX_PLAYLIST_ITEMS:-10}"
	OPUS_BITRATE="${OPUS_BITRATE:-0}"
	MAX_OUTPUT_MB="${MAX_OUTPUT_MB:-48}"
	POLL_TIMEOUT="${POLL_TIMEOUT:-30}"
	[[ "$MAX_PLAYLIST_ITEMS" =~ ^[0-9]+$ ]] && (( MAX_PLAYLIST_ITEMS >= 1 )) || MAX_PLAYLIST_ITEMS=10
	[[ "$MAX_OUTPUT_MB" =~ ^[0-9]+$ ]] || MAX_OUTPUT_MB=48
	[[ "$POLL_TIMEOUT" =~ ^[0-9]+$ ]] || POLL_TIMEOUT=30
}

load_env() {
	if [[ -f "$PROJECT_DIR/.env" ]]; then
		set -a
		source "$PROJECT_DIR/.env"
		set +a
	fi
	apply_defaults
}

log() {
	printf '[%s] %s\n' "$(date '+%F %T')" "$*" >>"$DATA_DIR/bot.log" 2>/dev/null || true
	printf '[%s] %s\n' "$(date '+%F %T')" "$*"
}

check_deps() {
	local missing=() cmd ok=1
	for cmd in curl jq yt-dlp ffmpeg; do
		if command -v "$cmd" >/dev/null 2>&1; then
			printf '  [ok] %s\n' "$cmd"
		else
			printf '  [FALTA] %s\n' "$cmd"
			missing+=("$cmd")
			ok=0
		fi
	done
	if command -v ffmpeg >/dev/null 2>&1; then
		local encoders
		encoders=$(ffmpeg -hide_banner -encoders 2>/dev/null || true)
		if printf '%s\n' "$encoders" | grep -q 'libopus'; then
			printf '  [ok] ffmpeg com libopus (codec Opus)\n'
		else
			printf '  [FALTA] ffmpeg sem libopus — instale o ffmpeg completo do apt\n'
			ok=0
		fi
		printf '  %s\n' "$(ffmpeg -version 2>/dev/null | head -n 1)"
	fi
	command -v yt-dlp >/dev/null 2>&1 && printf '  yt-dlp %s\n' "$(yt-dlp --version 2>/dev/null)"
	command -v jq >/dev/null 2>&1 && printf '  jq %s\n' "$(jq --version 2>/dev/null)"
	if (( ok == 0 )); then
		printf '\nInstale com:  sudo apt update && sudo apt install -y curl jq ffmpeg\n'
		printf 'E atualize o yt-dlp (o do apt fica velho): ./install.sh\n'
	fi
	return $(( 1 - ok ))
}

tg_send_chat_action() {
	curl -sS --max-time 10 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendChatAction" \
		--data-urlencode "chat_id=$1" \
		--data-urlencode "action=$2" >/dev/null 2>&1 || true
}

tg_send_message() {
	local chat_id="$1" text="$2" resp
	resp=$(curl -sS --max-time 30 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
		--data-urlencode "chat_id=${chat_id}" \
		--data-urlencode "text=${text}" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendMessage: $resp"
		return 1
	fi
}

tg_send_audio() {
	local chat_id="$1" file="$2" title="$3" performer="$4" duration="$5" resp
	tg_send_chat_action "$chat_id" "upload_audio"
	local args=(
		-F "chat_id=${chat_id}"
		-F "audio=@${file};type=audio/opus"
		-F "title=${title:0:180}"
	)
	[[ -n "$performer" ]] && args+=(-F "performer=${performer:0:180}")
	[[ "$duration" =~ ^[0-9]+$ ]] && (( duration > 0 )) && args+=(-F "duration=${duration}")
	resp=$(curl -sS --max-time 900 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendAudio" \
		"${args[@]}" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendAudio: $resp"
		return 1
	fi
	printf '%s' "$resp" | jq -r '.result.audio.file_id // empty'
}

tg_send_audio_by_id() {
	local chat_id="$1" fid="$2" title="$3" performer="$4" duration="$5" resp
	tg_send_chat_action "$chat_id" "upload_audio"
	local args=(
		-F "chat_id=${chat_id}"
		-F "audio=${fid}"
		-F "title=${title:0:180}"
	)
	[[ -n "$performer" ]] && args+=(-F "performer=${performer:0:180}")
	[[ "$duration" =~ ^[0-9]+$ ]] && (( duration > 0 )) && args+=(-F "duration=${duration}")
	resp=$(curl -sS --max-time 60 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendAudio" \
		"${args[@]}" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendAudio (cache): $resp"
		return 1
	fi
}

tg_send_video() {
	local chat_id="$1" file="$2" title="$3" duration="$4" thumb="${5:-}" resp mime
	tg_send_chat_action "$chat_id" "upload_video"
	case "$file" in
		*.webm) mime='video/webm' ;;
		*.mkv) mime='video/x-matroska' ;;
		*.mov) mime='video/quicktime' ;;
		*) mime='video/mp4' ;;
	esac
	local args=(
		-F "chat_id=${chat_id}"
		-F "video=@${file};type=${mime}"
		-F "title=${title:0:180}"
		-F "supports_streaming=true"
	)
	[[ -n "$thumb" && -s "$thumb" ]] && args+=(-F "thumb=@${thumb};type=image/jpeg")
	[[ "$duration" =~ ^[0-9]+$ ]] && (( duration > 0 )) && args+=(-F "duration=${duration}")
	resp=$(curl -sS --max-time 900 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendVideo" \
		"${args[@]}" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendVideo: $resp"
		return 1
	fi
	printf '%s' "$resp" | jq -r '.result.video.file_id // empty'
}

tg_send_video_by_id() {
	local chat_id="$1" fid="$2" title="$3" duration="$4" resp
	tg_send_chat_action "$chat_id" "upload_video"
	local args=(
		-F "chat_id=${chat_id}"
		-F "video=${fid}"
		-F "title=${title:0:180}"
		-F "supports_streaming=true"
	)
	[[ "$duration" =~ ^[0-9]+$ ]] && (( duration > 0 )) && args+=(-F "duration=${duration}")
	resp=$(curl -sS --max-time 60 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendVideo" \
		"${args[@]}" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendVideo (cache): $resp"
		return 1
	fi
}

tg_send_keyboard() {
	local chat_id="$1" text="$2" batch_id="$3" payload resp
	payload=$(jq -cn --arg chat_id "$chat_id" --arg text "$text" \
		--arg audio_cb "audio:${batch_id}" --arg video_cb "video:${batch_id}" \
		'{chat_id:$chat_id, text:$text, reply_markup:{inline_keyboard:[[{text:"Áudio", callback_data:$audio_cb}, {text:"Vídeo", callback_data:$video_cb}]]}}') || return 1
	resp=$(curl -sS --max-time 30 -X POST -H 'Content-Type: application/json' \
		--data-binary "$payload" \
		"https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO sendMessage (teclado): $resp"
		return 1
	fi
}

tg_answer_callback() {
	local callback_id="$1" text="${2:-}" resp
	resp=$(curl -sS --max-time 15 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/answerCallbackQuery" \
		--data-urlencode "callback_query_id=${callback_id}" \
		--data-urlencode "text=${text}" 2>/dev/null) || return 1
	printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1
}

tg_edit_message() {
	local chat_id="$1" msg_id="$2" text="$3" markup="${4:-}" payload resp
	[[ "$msg_id" =~ ^[0-9]+$ ]] || return 1
	if [[ -n "$markup" ]]; then
		payload=$(jq -cn --arg chat_id "$chat_id" --argjson message_id "$msg_id" --arg text "$text" \
			--argjson reply_markup "$markup" \
			'{chat_id:$chat_id, message_id:$message_id, text:$text, reply_markup:$reply_markup}') || return 1
	else
		payload=$(jq -cn --arg chat_id "$chat_id" --argjson message_id "$msg_id" --arg text "$text" \
			'{chat_id:$chat_id, message_id:$message_id, text:$text}') || return 1
	fi
	resp=$(curl -sS --max-time 30 -X POST -H 'Content-Type: application/json' \
		--data-binary "$payload" \
		"https://api.telegram.org/bot${BOT_TOKEN}/editMessageText" 2>/dev/null) || return 1
	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "ERRO editMessage: $resp"
		return 1
	fi
}

tg_delete_message() {
	local chat_id="$1" msg_id="$2" resp
	[[ "$msg_id" =~ ^[0-9]+$ ]] || return 1
	resp=$(curl -sS --max-time 15 -X POST \
		"https://api.telegram.org/bot${BOT_TOKEN}/deleteMessage" \
		--data-urlencode "chat_id=${chat_id}" \
		--data-urlencode "message_id=${msg_id}" 2>/dev/null) || return 1
	printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1
}

tg_get_me() {
	local resp
	resp=$(curl -sS --max-time 15 \
		"https://api.telegram.org/bot${BOT_TOKEN}/getMe" 2>/dev/null) || return 1
	printf '%s' "$resp" | jq -r 'if .ok then .result.username else empty end' 2>/dev/null
}

sanitize_one_line() {
	local s="${1:-}"
	s="${s//$'\n'/ }"
	s="${s//$'\r'/ }"
	s="${s//$'\t'/ }"
	printf '%s' "$s"
}

extract_urls() {
	local text="$1" url
	local -a raw=()
	local trim_re='[].,;:!?)]$'
	mapfile -t raw < <(printf '%s\n' "$text" | grep -oE 'https?://[^[:space:]]+' || true)
	for url in "${raw[@]}"; do
		while [[ "$url" =~ $trim_re ]]; do
			url="${url:0:${#url}-1}"
		done
		[[ -n "$url" ]] && printf '%s\n' "$url"
	done
}

is_youtube_url() {
	[[ "$1" =~ ^https?://([A-Za-z0-9-]+\.)*(youtube\.com|youtu\.be|youtube-nocookie\.com)([/?#:]|$) ]]
}

is_supported_url() {
	[[ "$1" =~ ^https?://([A-Za-z0-9-]+\.)*(youtube\.com|youtu\.be|youtube-nocookie\.com|soundcloud\.com|tiktok\.com|instagram\.com|twitter\.com|x\.com|vimeo\.com|reddit\.com|twitch\.tv|dailymotion\.com|bandcamp\.com)([/?#:]|$) ]]
}

is_allowed_chat() {
	local chat_id="$1" allowed
	[[ -z "${ALLOWED_CHAT_IDS:-}" ]] && return 0
	allowed="${ALLOWED_CHAT_IDS//[[:space:]]/}"
	case ",${allowed}," in
		*",$chat_id,"*) return 0 ;;
	esac
	return 1
}

is_playlist_url() {
	local url="$1"
	local playlist_re='youtube\.com/playlist\?'
	local list_re='[?&]list=' v_re='[?&]v='
	if [[ "$url" =~ $playlist_re ]]; then
		return 0
	fi
	if [[ "$url" =~ $list_re ]] && ! [[ "$url" =~ $v_re ]] && ! [[ "$url" =~ ^https?://youtu\.be/ ]]; then
		return 0
	fi
	return 1
}

expand_url() {
	local url="$1" out line
	if ! is_playlist_url "$url"; then
		printf '%s\n' "$url"
		return 0
	fi
	set_cookie_args
	out=$(yt-dlp --no-warnings --skip-download --flat-playlist \
		--playlist-end "$MAX_PLAYLIST_ITEMS" --print webpage_url \
		"${COOKIE_ARGS[@]}" -- "$url" 2>/dev/null) || return 1
	while IFS= read -r line; do
		[[ -n "$line" ]] && printf '%s\n' "$line"
	done <<<"$out"
	if [[ -z "$out" ]]; then
		printf '%s\n' "$url"
	fi
}

set_cookie_args() {
	COOKIE_ARGS=()
	if [[ -n "${COOKIES_FILE:-}" && -f "$COOKIES_FILE" ]]; then
		COOKIE_ARGS=(--cookies "$COOKIES_FILE")
	fi
}

cache_get() {
	local mode="$1" url="$2"
	[[ -f "$CACHE_FILE" ]] || return 1
	awk -F '\t' -v m="$mode" -v u="$url" '$1==m && $2==u {print $3"\t"$4"\t"$5"\t"$6; found=1; exit} END{exit !found}' "$CACHE_FILE"
}

cache_store() {
	local mode="$1" url="$2" fid="$3" title="${4:-}" performer="${5:-}" duration="${6:-}" tmp
	[[ -n "$fid" ]] || return 0
	mkdir -p "$DATA_DIR"
	tmp="${CACHE_FILE}.tmp.$$"
	if [[ -f "$CACHE_FILE" ]]; then
		awk -F '\t' -v m="$mode" -v u="$url" '!($1==m && $2==u)' "$CACHE_FILE" > "$tmp" || true
	else
		: > "$tmp"
	fi
	printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$mode" "$url" "$fid" "$title" "$performer" "$duration" >> "$tmp"
	mv "$tmp" "$CACHE_FILE"
}

download_and_send() {
	local chat_id="$1" url="$2" idx="$3" total="$4" mode="${5:-audio}" progress_log="${6:-}" height="${7:-0}"
	local workdir meta title="" performer="" duration="" out file size limit errlog thumb_url="" thumb_file="" fid="" fmt_selector="" fallback_selector=""

	if [[ "$mode" == "video" ]]; then
		mkdir -p "$DATA_DIR/work-video"
		workdir=$(mktemp -d "$DATA_DIR/work-video/tg-music-bot.XXXXXX") || return 1
	else
		workdir=$(mktemp -d "${TMPDIR:-/tmp}/tg-music-bot.XXXXXX") || return 1
	fi
	errlog="$workdir/yt-dlp.err"
	set_cookie_args

	meta=$(yt-dlp --no-warnings --no-playlist --skip-download -j "${COOKIE_ARGS[@]}" -- "$url" 2>"$errlog") || {
		log "yt-dlp -j falhou para $url: $(tail -n 3 "$errlog" 2>/dev/null)"
		tg_send_message "$chat_id" "Não consegui ler esse link. Ele pode ser privado, ter sido removido ou o yt-dlp precisa atualizar (rode ./install.sh)." || true
		rm -rf "$workdir"
		return 1
	}
	title=$(sanitize_one_line "$(printf '%s' "$meta" | jq -r '.title // "Sem título"' 2>/dev/null)")
	performer=$(sanitize_one_line "$(printf '%s' "$meta" | jq -r '.uploader // .channel // empty' 2>/dev/null)")
	duration=$(printf '%s' "$meta" | jq -r 'if (.duration|type) == "number" then (.duration|floor) else empty end' 2>/dev/null)
	thumb_url=$(printf '%s' "$meta" | jq -r '.thumbnail // empty' 2>/dev/null)

	if [[ "$mode" == "video" ]]; then
		if [[ "$height" =~ ^[0-9]+$ ]] && (( height > 0 )); then
			fmt_selector="bestvideo[ext=mp4][vcodec^=avc1][height<=${height}]+bestaudio[ext=m4a]/bestvideo[ext=mp4][height<=${height}]+bestaudio/best[ext=mp4][height<=${height}]"
			fallback_selector="bestvideo[height<=${height}]+bestaudio/best[height<=${height}]"
		else
			fmt_selector='bestvideo[ext=mp4][vcodec^=avc1]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio/best[ext=mp4]'
			fallback_selector='bestvideo+bestaudio/best'
		fi
		if ! yt-dlp --no-warnings --no-playlist --restrict-filenames \
			-f "$fmt_selector" \
			--max-filesize "${MAX_OUTPUT_MB}M" "${COOKIE_ARGS[@]}" \
			-o "$workdir/%(id)s.%(ext)s" -- "$url" >"${progress_log:-/dev/null}" 2>"$errlog"; then
			if ! yt-dlp --no-warnings --no-playlist --restrict-filenames \
				-f "$fallback_selector" \
				--merge-output-format webm --max-filesize "${MAX_OUTPUT_MB}M" "${COOKIE_ARGS[@]}" \
				-o "$workdir/%(id)s.%(ext)s" -- "$url" >"${progress_log:-/dev/null}" 2>"$errlog"; then
				log "download falhou para $url: $(tail -n 3 "$errlog" 2>/dev/null)"
				tg_send_message "$chat_id" "Falha ao baixar/converter \"$title\". Veja o log em data/bot.log — se persistir, rode ./install.sh para atualizar o yt-dlp." || true
				rm -rf "$workdir"
				return 1
			fi
		fi
		file=$(find "$workdir" -maxdepth 1 -type f \( -name '*.mp4' -o -name '*.webm' -o -name '*.mkv' -o -name '*.mov' \) -print -quit 2>/dev/null)
		if [[ -z "${file:-}" || ! -f "$file" ]]; then
			log "nenhum arquivo de vídeo gerado para $url"
			tg_send_message "$chat_id" "O download terminou, mas nenhum arquivo de vídeo foi gerado. Confira se o ffmpeg está instalado (./bot.sh --check)." || true
			rm -rf "$workdir"
			return 1
		fi
		if [[ -n "$thumb_url" ]]; then
			if curl -sS --max-time 20 -o "$workdir/thumb.jpg" "$thumb_url" 2>/dev/null && ffmpeg -y -v error -i "$workdir/thumb.jpg" -vf 'scale=320:-1' "$workdir/thumb-small.jpg" 2>/dev/null; then
				thumb_file="$workdir/thumb-small.jpg"
			fi
		fi
	else
		if ! yt-dlp --no-warnings --no-playlist --restrict-filenames \
			-f 'bestaudio/bestaudio.*' \
			--extract-audio --audio-format opus --audio-quality "$OPUS_BITRATE" "${COOKIE_ARGS[@]}" \
			-o "$workdir/%(id)s.%(ext)s" -- "$url" >"${progress_log:-/dev/null}" 2>"$errlog"; then
			log "download falhou para $url: $(tail -n 3 "$errlog" 2>/dev/null)"
			tg_send_message "$chat_id" "Falha ao baixar/converter \"$title\". Veja o log em data/bot.log — se persistir, rode ./install.sh para atualizar o yt-dlp." || true
			rm -rf "$workdir"
			return 1
		fi
		file=$(find "$workdir" -maxdepth 1 -type f -name '*.opus' -print -quit 2>/dev/null)
		if [[ -z "${file:-}" || ! -f "$file" ]]; then
			log "nenhum .opus gerado para $url"
			tg_send_message "$chat_id" "O download terminou, mas nenhum arquivo Opus foi gerado. Confira se o ffmpeg está instalado (./bot.sh --check)." || true
			rm -rf "$workdir"
			return 1
		fi
		if [[ -n "$thumb_url" ]]; then
			if curl -sS --max-time 20 -o "$workdir/cover.jpg" "$thumb_url" 2>/dev/null && ffmpeg -y -v error -i "$workdir/cover.jpg" -vf 'scale=500:-1' "$workdir/cover-small.jpg" 2>/dev/null; then
				if ffmpeg -y -v error -i "$file" -i "$workdir/cover-small.jpg" -map 0:a -map 1 -c:a copy -metadata:s:v title="Album cover" -disposition:v attached_pic "$workdir/covered.opus" 2>/dev/null; then
					file="$workdir/covered.opus"
				fi
			fi
		fi
	fi

	size=$(wc -c <"$file" | tr -d ' ')
	limit=$(( MAX_OUTPUT_MB * 1024 * 1024 ))
	if (( size > limit )); then
		local size_mb
		size_mb=$(awk -v s="$size" 'BEGIN { printf "%.1f", s / 1048576 }')
		tg_send_message "$chat_id" "\"$title\" ficou com ${size_mb} MB e passa do limite de envio (${MAX_OUTPUT_MB} MB). Abortando este item." || true
		rm -rf "$workdir"
		return 1
	fi

	if [[ "$mode" == "video" ]]; then
		if fid=$(tg_send_video "$chat_id" "$file" "$title" "$duration" "$thumb_file"); then
			log "ok: $title ($file)"
			cache_store video "$url" "$fid" "$title" "$performer" "$duration"
		else
			tg_send_message "$chat_id" "Baixei \"$title\", mas o Telegram recusou o envio. Mais detalhes em data/bot.log." || true
		fi
	else
		if fid=$(tg_send_audio "$chat_id" "$file" "$title" "$performer" "$duration"); then
			log "ok: $title ($file)"
			cache_store audio "$url" "$fid" "$title" "$performer" "$duration"
		else
			tg_send_message "$chat_id" "Baixei \"$title\", mas o Telegram recusou o envio. Mais detalhes em data/bot.log." || true
		fi
	fi

	case "$workdir" in
		"${TMPDIR:-/tmp}"/tg-music-bot.*|"$DATA_DIR"/work-video/tg-music-bot.*) rm -rf "$workdir" ;;
	esac
}

handle_message() {
	local chat_id="$1" text="$2" batch_id="${3:-}"
	local first_word url
	first_word=$(printf '%s' "$text" | awk 'NR==1{print $1}')

	case "$first_word" in
		/start|/help)
			tg_send_message "$chat_id" "Manda um link (YouTube, SoundCloud, TikTok, Instagram…) que eu pergunto se é áudio ou vídeo." || true
			return 0
			;;
		/id)
			tg_send_message "$chat_id" "Seu chat_id é: ${chat_id}" || true
			return 0
			;;
	esac

	if ! is_allowed_chat "$chat_id"; then
		log "ignorado (chat não permitido): $chat_id"
		return 0
	fi

	local -a urls=() media_urls=() entries=() expanded=()
	mapfile -t urls < <(extract_urls "$text")
	for url in "${urls[@]:-}"; do
		[[ -z "$url" ]] && continue
		if is_supported_url "$url"; then
			media_urls+=("$url")
		fi
	done

	if (( ${#media_urls[@]} == 0 )); then
		if (( ${#urls[@]} > 0 )); then
			tg_send_message "$chat_id" "Não suporto esse link. Aceito YouTube, SoundCloud, TikTok, Instagram, X/Twitter, Vimeo, Reddit e Twitch." || true
		else
			tg_send_message "$chat_id" "Manda um link (YouTube, SoundCloud, TikTok, Instagram…) que eu pergunto se é áudio ou vídeo." || true
		fi
		return 0
	fi

	tg_send_chat_action "$chat_id" "typing"
	for url in "${media_urls[@]}"; do
		mapfile -t expanded < <(expand_url "$url") || true
		if (( ${#expanded[@]} == 0 )); then
			tg_send_message "$chat_id" "Não consegui abrir esse link. Confira se ele é público e tente de novo." || true
			continue
		fi
		entries+=("${expanded[@]}")
	done

	if (( ${#entries[@]} == 0 )); then
		return 0
	fi

	[[ -n "$batch_id" ]] || batch_id="$(date +%s)-$$-$RANDOM"
	mkdir -p "$DATA_DIR/pending"
	find "$DATA_DIR/pending" -type f -mtime +0 -delete 2>/dev/null || true
	printf '%s\n' "${entries[@]}" > "$DATA_DIR/pending/${batch_id}.urls"
	if (( ${#entries[@]} == 1 )); then
		tg_send_keyboard "$chat_id" "Recebi 1 link. O que baixar?" "$batch_id" || true
	else
		tg_send_keyboard "$chat_id" "Recebi ${#entries[@]} links. O que baixar?" "$batch_id" || true
	fi
}

build_quality_keyboard() {
	local chat_id="$1" msg_id="$2" batch_id="$3" first_url="$4"
	local meta="" present=0 total_bytes=0 size_mb=0 label="" buttons='[]' markup="" h
	tg_edit_message "$chat_id" "$msg_id" "Qualidade do vídeo: buscando opções…" '{"inline_keyboard":[]}' || true
	set_cookie_args
	meta=$(yt-dlp --no-warnings --no-playlist --skip-download -j "${COOKIE_ARGS[@]}" -- "$first_url" 2>/dev/null) || meta=""
	for h in 1080 720 480 360; do
		present=0
		size_mb=0
		if [[ -n "$meta" ]]; then
			present=$(printf '%s' "$meta" | jq -r --argjson h "$h" '[.formats[]? | select(.ext=="mp4" and ((.vcodec // "") | startswith("avc1")) and .height==$h)] | length' 2>/dev/null || printf '0')
			if [[ "$present" == "0" ]]; then
				continue
			fi
			total_bytes=$(printf '%s' "$meta" | jq -r --argjson h "$h" '(([.formats[]? | select(.ext=="mp4" and ((.vcodec // "") | startswith("avc1")) and .height==$h) | (.filesize // .filesize_approx // 0)] | max // 0) + ([.formats[]? | select(.acodec != null and .acodec != "none" and .ext=="m4a") | (.filesize // .filesize_approx // 0)] | max // 0))' 2>/dev/null || printf '0')
			[[ "$total_bytes" =~ ^[0-9]+$ ]] || total_bytes=0
			if (( total_bytes > MAX_OUTPUT_MB * 1048576 )) && [[ "$buttons" != "[]" ]]; then
				continue
			fi
			size_mb=$(( total_bytes / 1048576 ))
		fi
		label="${h}p"
		if (( size_mb > 0 )); then
			label="${h}p (${size_mb} MB)"
		fi
		buttons=$(printf '%s' "$buttons" | jq -c --arg text "$label" --arg cb "vq:${h}:${batch_id}" '. + [[{text:$text, callback_data:$cb}]]' 2>/dev/null || printf '[]')
	done
	if [[ "$buttons" == "[]" ]]; then
		buttons=$(jq -cn --arg batch "$batch_id" '[[{text:"1080p",callback_data:("vq:1080:"+$batch)}],[{text:"720p",callback_data:("vq:720:"+$batch)}],[{text:"480p",callback_data:("vq:480:"+$batch)}],[{text:"360p",callback_data:("vq:360:"+$batch)}]]')
	fi
	markup=$(printf '%s' "$buttons" | jq -c --arg cb "audio:${batch_id}" '{inline_keyboard: (. + [[{text:"Áudio", callback_data:$cb}]])}')
	tg_edit_message "$chat_id" "$msg_id" "Qualidade do vídeo:" "$markup" || true
}

handle_callback() {
	local callback_id="$1" data="$2" chat_id="$3" msg_id="${4:-}"
	log "callback recebido: $data"
	local prefix="" rest="" height=0 mode="" batch_id="" jobdir="" pending_file="" markup=""
	local -a entries=()

	prefix="${data%%:*}"
	case "$prefix" in
		cancel)
			batch_id="${data#*:}"
			if ! [[ "$batch_id" =~ ^[0-9A-Za-z-]+$ ]] || ! is_allowed_chat "$chat_id"; then
				tg_answer_callback "$callback_id" "Não autorizado" || true
				return 0
			fi
			jobdir="$DATA_DIR/jobs/$batch_id"
			if [[ -d "$jobdir" ]]; then
				local pgid=""
				touch "$jobdir/cancel"
				pgid=$(cat "$jobdir/pgid" 2>/dev/null || true)
				if [[ "$pgid" =~ ^[0-9]+$ ]]; then
					kill -TERM -- -"$pgid" 2>/dev/null || true
				fi
				tg_answer_callback "$callback_id" "Cancelando…" || true
			else
				tg_answer_callback "$callback_id" "Pedido expirado. Manda o link de novo." || true
			fi
			return 0
			;;
		audio)
			mode="audio"
			batch_id="${data#*:}"
			;;
		video)
			mode="video"
			batch_id="${data#*:}"
			;;
		vq)
			rest="${data#*:}"
			height="${rest%%:*}"
			batch_id="${rest#*:}"
			mode="video"
			;;
		*)
			tg_answer_callback "$callback_id" "" || true
			return 0
			;;
	esac

	if ! [[ "$batch_id" =~ ^[0-9A-Za-z-]+$ ]] || ! is_allowed_chat "$chat_id"; then
		tg_answer_callback "$callback_id" "Não autorizado" || true
		return 0
	fi
	pending_file="$DATA_DIR/pending/${batch_id}.urls"
	if [[ ! -f "$pending_file" ]]; then
		tg_answer_callback "$callback_id" "Pedido expirado. Manda o link de novo." || true
		return 0
	fi

	if [[ "$prefix" == "video" ]]; then
		mapfile -t entries < "$pending_file"
		tg_answer_callback "$callback_id" "" || true
		build_quality_keyboard "$chat_id" "$msg_id" "$batch_id" "${entries[0]:-}"
		return 0
	fi

	jobdir="$DATA_DIR/jobs/$batch_id"
	mkdir -p "$jobdir"
	mv "$pending_file" "$jobdir/entries.txt"
	printf '%s' "$chat_id" > "$jobdir/chat_id"
	printf '%s' "$mode" > "$jobdir/mode"
	printf '%s' "$height" > "$jobdir/height"
	printf '%s' "$msg_id" > "$jobdir/msg_id"
	tg_answer_callback "$callback_id" "" || true
	markup=$(jq -cn --arg cb "cancel:${batch_id}" '{inline_keyboard:[[{text:"Cancelar", callback_data:$cb}]]}')
	tg_edit_message "$chat_id" "$msg_id" "Na fila…" "$markup" || true
}

run_batch() {
	local batch_id="$1" jobdir="$DATA_DIR/jobs/$1"
	local chat_id="" mode="" height=0 i=0 entry="" cached="" c_fid="" c_title="" c_perf="" c_dur=""
	local -a entries=()
	mkdir -p "$jobdir"
	printf '%s' "$$" > "$jobdir/pid"
	ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ' > "$jobdir/pgid"
	chat_id=$(cat "$jobdir/chat_id" 2>/dev/null || true)
	mode=$(cat "$jobdir/mode" 2>/dev/null || true)
	height=$(cat "$jobdir/height" 2>/dev/null || true)
	[[ -n "$chat_id" && -n "$mode" ]] || return 1
	mapfile -t entries < "$jobdir/entries.txt"
	: > "$jobdir/progress.log"
	printf 'queued\n' > "$jobdir/state"
	for entry in "${entries[@]}"; do
		[[ -f "$jobdir/cancel" ]] && break
		[[ -z "$entry" ]] && continue
		i=$(( i + 1 ))
		printf '%s/%s\n' "$i" "${#entries[@]}" > "$jobdir/state"
		if cached=$(cache_get "$mode" "$entry"); then
			IFS=$'\t' read -r c_fid c_title c_perf c_dur <<< "$cached"
			if [[ "$mode" == "video" ]]; then
				if tg_send_video_by_id "$chat_id" "$c_fid" "$c_title" "$c_dur"; then
					log "ok (cache): $c_title"
					continue
				fi
			else
				if tg_send_audio_by_id "$chat_id" "$c_fid" "$c_title" "$c_perf" "$c_dur"; then
					log "ok (cache): $c_title"
					continue
				fi
			fi
			log "cache falhou, baixando de novo: $entry"
		fi
		download_and_send "$chat_id" "$entry" "$i" "${#entries[@]}" "$mode" "$jobdir/progress.log" "$height" || true
	done
	if [[ -f "$jobdir/cancel" ]]; then
		printf 'cancelled\n' > "$jobdir/state"
	else
		printf 'done\n' > "$jobdir/state"
	fi
}

manage_jobs() {
	local current_file="$DATA_DIR/current-job"
	local batch_id="" jobdir="" pid="" state="" i="" n="" pct="" text="" markup="" next="" chat_id="" msg_id=""
	mkdir -p "$DATA_DIR/jobs"
	if [[ -f "$current_file" ]]; then
		batch_id=$(cat "$current_file" 2>/dev/null || true)
		if [[ "$batch_id" =~ ^[0-9A-Za-z-]+$ ]]; then
			jobdir="$DATA_DIR/jobs/$batch_id"
			pid=$(cat "$jobdir/pid" 2>/dev/null || true)
			chat_id=$(cat "$jobdir/chat_id" 2>/dev/null || true)
			msg_id=$(cat "$jobdir/msg_id" 2>/dev/null || true)
			if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
				state=$(cat "$jobdir/state" 2>/dev/null || true)
				if [[ "$state" =~ ^[0-9]+/[0-9]+$ ]]; then
					i="${state%/*}"
					n="${state#*/}"
					pct=$(tr '\r' '\n' < "$jobdir/progress.log" 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)?%' | tail -n 1)
					text="Baixando $i/$n…"
					[[ -n "$pct" ]] && text="Baixando $i/$n — $pct"
					if [[ "$text" != "$LAST_STATUS_TEXT" ]]; then
						markup=$(jq -cn --arg cb "cancel:${batch_id}" '{inline_keyboard:[[{text:"Cancelar", callback_data:$cb}]]}')
						tg_edit_message "$chat_id" "$msg_id" "$text" "$markup" || true
						LAST_STATUS_TEXT="$text"
					fi
				fi
				return 0
			fi
			if [[ -f "$jobdir/cancel" ]]; then
				tg_edit_message "$chat_id" "$msg_id" "Cancelado" '{"inline_keyboard":[]}' || true
			else
				tg_delete_message "$chat_id" "$msg_id" || true
			fi
			rm -rf "$jobdir"
		fi
		rm -f "$current_file"
		LAST_STATUS_TEXT=""
	fi
	next=$(ls "$DATA_DIR/jobs" 2>/dev/null | grep -E '^[0-9A-Za-z-]+$' | sort -n | head -n 1)
	if [[ -n "$next" ]]; then
		printf '%s' "$next" > "$current_file"
		setsid "$0" --run-batch "$next" >> "$DATA_DIR/jobs/$next/worker.log" 2>&1 < /dev/null &
	fi
}

poll_once() {
	local resp count i update_id chat_id text cb_id cb_data cb_chat cb_msg poll_wait
	poll_wait=$POLL_TIMEOUT
	(( poll_wait > 5 )) && poll_wait=5
	resp=$(curl -sS --max-time $(( poll_wait + 15 )) \
		"https://api.telegram.org/bot${BOT_TOKEN}/getUpdates?timeout=${poll_wait}&offset=${OFFSET}&allowed_updates=%5B%22message%22%2C%22callback_query%22%5D" \
		2>/dev/null) || { sleep 3; return 0; }

	if ! printf '%s' "$resp" | jq -e '.ok == true' >/dev/null 2>&1; then
		log "getUpdates recusado: $(printf '%s' "$resp" | jq -r '.description // .error_code // "sem detalhes"' 2>/dev/null)"
		sleep 5
		return 0
	fi

	count=$(printf '%s' "$resp" | jq -r '.result | length' 2>/dev/null) || return 0
	[[ "$count" =~ ^[0-9]+$ ]] || return 0

	for (( i = 0; i < count; i++ )); do
		update_id=$(printf '%s' "$resp" | jq -r ".result[$i].update_id // empty")
		[[ "$update_id" =~ ^[0-9]+$ ]] || continue
		cb_data=$(printf '%s' "$resp" | jq -r ".result[$i].callback_query.data // empty")
		if [[ -n "$cb_data" ]]; then
			cb_id=$(printf '%s' "$resp" | jq -r ".result[$i].callback_query.id // empty")
			cb_chat=$(printf '%s' "$resp" | jq -r ".result[$i].callback_query.message.chat.id // empty")
			cb_msg=$(printf '%s' "$resp" | jq -r ".result[$i].callback_query.message.message_id // empty")
			if [[ -n "$cb_id" && -n "$cb_chat" ]]; then
				handle_callback "$cb_id" "$cb_data" "$cb_chat" "$cb_msg" || true
			fi
		else
			chat_id=$(printf '%s' "$resp" | jq -r ".result[$i].message.chat.id // empty")
			text=$(printf '%s' "$resp" | jq -r ".result[$i].message.text // empty")
			if [[ -n "$chat_id" && -n "$text" ]]; then
				handle_message "$chat_id" "$text" "$update_id" || true
			fi
		fi
		OFFSET=$(( update_id + 1 ))
		printf '%s' "$OFFSET" >"$OFFSET_FILE" 2>/dev/null || true
	done
}

main() {
	case "${1:-}" in
		--help|-h)
			cat <<'EOF'
Uso:
  ./bot.sh            Inicia o bot (long polling)
  ./bot.sh --check    Verifica dependências e token, sem iniciar
  ./bot.sh --help     Esta ajuda
EOF
			return 0
			;;
	esac

	load_env
	mkdir -p "$DATA_DIR"

	if [[ "${1:-}" == "--run-batch" ]]; then
		run_batch "${2:-}"
		return $?
	fi

	printf 'Verificando dependências…\n'
	if ! check_deps; then
		printf '\nCorrija as dependências acima (ou rode ./install.sh) e tente de novo.\n'
		return 1
	fi

	if [[ -z "$BOT_TOKEN" || "$BOT_TOKEN" == *"SEU_TOKEN"* || "$BOT_TOKEN" != *:* ]]; then
		printf '\n[FALTA] BOT_TOKEN não configurado no .env (token do BotFather).\n'
		printf 'Copie .env.example para .env e cole o token lá (nunca compartilhe esse token).\n'
		return 1
	fi

	local bot_user
	bot_user=$(tg_get_me)
	if [[ -z "$bot_user" ]]; then
		printf '\n[FALHA] Token recusado pelo Telegram (getMe). Gere um token novo no BotFather (/revoke) e atualize o .env.\n'
		return 1
	fi
	printf '  [ok] token válido — bot: @%s\n' "$bot_user"

	[[ "${1:-}" == "--check" ]] && { printf '\nTudo certo. Inicie com ./bot.sh\n'; return 0; }

	if [[ -f "$OFFSET_FILE" ]]; then
		OFFSET=$(cat "$OFFSET_FILE" 2>/dev/null || echo 0)
		[[ "$OFFSET" =~ ^[0-9]+$ ]] || OFFSET=0
	fi

	if [[ -z "$ALLOWED_CHAT_IDS" ]]; then
		log "AVISO: ALLOWED_CHAT_IDS vazio — qualquer pessoa que achar o bot pode usá-lo. Rode /id no privado, coloque seu id no .env e reinicie."
	fi
	log "bot iniciado (@$bot_user) — limite ${MAX_PLAYLIST_ITEMS}/playlist, melhor qualidade disponível (opus q${OPUS_BITRATE}), máx ${MAX_OUTPUT_MB} MB/item"

	while true; do
		poll_once
		manage_jobs
	done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
fi
