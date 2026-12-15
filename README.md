### telegram-music-bot

Bot de Telegram feito em bash (curl + jq). Você manda um link, ele
pergunta se quer áudio ou vídeo, baixa com yt-dlp, converte com ffmpeg
e devolve o arquivo. O temporário é apagado depois do envio.

Funciona com YouTube (incluindo Shorts, Music e playlist), SoundCloud,
TikTok, Instagram, X/Twitter, Vimeo, Reddit, Twitch, Dailymotion e
Bandcamp.

### como usar

Manda `/start` pra conversar com o bot e depois só colar o link.

Ele responde com dois botões:

- **Áudio** — melhor áudio disponível, convertido pra Opus na qualidade
  máxima (`OPUS_BITRATE=0`). Arquivo maior que em 128k, é o preço.
- **Vídeo** — abre a lista de qualidades (1080p, 720p...) com o tamanho
  estimado de cada uma. Toca na que quiser; baixa em mp4.

Dá pra mandar vários links numa mensagem só, o contador mostra o total
(`Baixando 1/2`, `2/2`...). Durante o download aparece um botão
**Cancelar** na mensagem de progresso.

Link de playlist do YouTube baixa item por item, até o teto do
`MAX_PLAYLIST_ITEMS` (10 por padrão). Vídeo com `&list=RD...` no link
baixa só aquele vídeo, não a rádio inteira.

Se mandar o mesmo link com o mesmo formato de novo, ele reenvia do
cache do Telegram em vez de baixar outra vez.

Comandos: `/start` e `/help` mostram as instruções, `/id` devolve o seu
chat_id (pra usar na lista de acesso abaixo).

### instalação

Precisa de um bot criado no [@BotFather](https://t.me/BotFather) — o
meu é o `@B16MusicBOT`, o seu vai ter outro nome.

```bash
git clone https://github.com/WhoFoss/telegram-music-bot.git
cd telegram-music-bot
chmod +x bot.sh install.sh tests/test_urls.sh
./install.sh
```

O `install.sh` instala curl/jq/ffmpeg pelo apt (se faltar) e baixa um
yt-dlp atual em `~/.local/bin` — o yt-dlp do apt envelhece rápido e para
de funcionar do nada, por isso ele não usa esse.

Depois edita o `.env` que o install cria e cola o token:

```ini
BOT_TOKEN=123456789:AA...        # token do BotFather
ALLOWED_CHAT_IDS=                # vazio = qualquer um pode usar
COOKIES_FILE=                    # opcional, ver abaixo
MAX_PLAYLIST_ITEMS=10
OPUS_BITRATE=0                   # 0 = melhor qualidade; 128K = arquivo menor
MAX_OUTPUT_MB=48
```

O token é uma senha. Se vazar, revoga no BotFather com `/revoke` e põe
outro. O `.env` já está no `.gitignore` e o install deixa ele com
permissão 600.

Recomendo travar o bot só pra você: roda ele uma vez, manda `/id` na
conversa, cola o número em `ALLOWED_CHAT_IDS` e reinicia. Sem isso,
qualquer um que achar o bot pode te gastar banda e disco.

Pra testar e rodar:

```bash
./bot.sh --check     # confere dependências e valida o token
./bot.sh             # fica rodando no terminal
```

Pra deixar rodando de verdade, uso um serviço systemd simples assim:

```ini
[Unit]
Description=Telegram Music Bot
After=network.target

[Service]
Type=simple
WorkingDirectory=/opt/telegram-music-bot
ExecStart=/opt/telegram-music-bot/bot.sh
Restart=always
RestartSec=5
Environment=PATH=/usr/local/bin:/usr/bin:/bin

[Install]
WantedBy=multi-user.target
```

`systemctl enable --now telegram-music-bot` e `journalctl -u
telegram-music-bot -f` pra ver o log.

### cookies (opcional)

Alguns sites pedem login (Instagram, TikTok, vídeo de idade/geo). Se
precisar, exporta um `cookies.txt` do seu navegador (extensão tipo
"Get cookies.txt LOC", estando logado), joga o arquivo numa pasta do
servidor e aponta `COOKIES_FILE=/caminho/cookies.txt` no `.env`.

Trata esse arquivo como senha também: não commita, não compartilha.

### limites e problemas

- Arquivo maior que 48 MB não é enviado (limite de upload do Telegram
  pra bots). Áudio longo nessa qualidade passa fácil — nesses casos
  baixa em 128K (`OPUS_BITRATE=128K`) ou em partes.
- Um download por vez. O resto fica na fila e os botões de cancelar
  param o item atual.
- Com a máquina desligada o bot fica offline, é o preço de rodar local.
- Link privado, removido ou com bloqueio regional o yt-dlp não abre.
- Download começou a falhar do nada: quase sempre é yt-dlp velho. Roda
  `./install.sh` de novo e olha o `data/bot.log`.
- Bot não responde: confere se ele está rodando (`./bot.sh --check`,
  `ps aux | grep bot.sh`) e se o token não foi revogado.
- Reenvio duplicado depois de reiniciar no meio de um download pode
  acontecer — o offset fica em `data/offset` e o item é reprocessado.

### testes

```bash
./tests/test_urls.sh
```

Cobre extração/validação de URL, domínios suportados, allowlist, o
contador da mensagem e o fluxo dos botões com stubs (não baixa nada).

---

Baixa só o que você tem direito de baixar.
