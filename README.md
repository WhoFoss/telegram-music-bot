# 🎵 B16MusicBOT — YouTube → Opus no Telegram

Bot 100% em **shell script** (bash + `curl` + `jq` + `yt-dlp` + `ffmpeg`).
Você envia um link do YouTube, ele baixa o áudio, converte para **Opus**
e devolve a música como arquivo de áudio no Telegram — rodando na sua máquina.

```
você manda o link ──▶ bot baixa (yt-dlp) ──▶ converte p/ Opus (ffmpeg)
                  ──▶ envia o áudio (Telegram API) ──▶ apaga o temporário
```

## Como usar

1. Abra conversa com o bot no Telegram e mande **`/start`**
2. Envie o link (vale vídeo, Shorts, YouTube Music, playlist, ou vários links de YouTube, SoundCloud, TikTok, Instagram, X/Twitter, Vimeo ou Reddit)
3. Toque em **Áudio** (Opus na melhor qualidade) ou em **Vídeo** e escolha a qualidade (1080p/720p/480p/360p, com tamanho estimado); receba o arquivo. Durante o download dá pra tocar em **Cancelar** na mensagem de progresso

> **Qualidade automática:** sem perguntar nada, o bot baixa sempre o melhor
> áudio disponível no YouTube e converte para Opus na **melhor qualidade**
> (`--audio-quality 0` = VBR máximo do ffmpeg). Os arquivos ficam maiores
> que em 128K — é o preço da qualidade máxima.

Comandos: `/start` `/help` `/id` (seu chat_id, para a lista de acesso).

**Playlist:** manda o link da playlist (`youtube.com/playlist?list=...`)
que o bot baixa item por item, até o limite `MAX_PLAYLIST_ITEMS`
(padrão: **10**). Link de vídeo — mesmo com `&list=RD...` (rádio) na URL —
baixa só aquele vídeo. Qualidade do Opus e limite de tamanho ficam no
`.env` — ver abaixo.

## Instalação

Pré-requisitos já criados: um bot no [@BotFather](https://t.me/BotFather)
(deu certo: **@B16MusicBOT**).

```bash
cd ~/projetos/telegram-music-bot     # ajuste se o caminho for outro
chmod +x bot.sh install.sh tests/test_urls.sh
./install.sh                         # instala curl/jq/ffmpeg (apt) + yt-dlp atual
```

Depois disso, **edite o `.env`** (criado pelo install) e cole o token:

```ini
BOT_TOKEN=123456789:AA...           # token NOVO do BotFather
ALLOWED_CHAT_IDS=                   # vazio por enquanto
MAX_PLAYLIST_ITEMS=10
OPUS_BITRATE=0
MAX_OUTPUT_MB=48
```

> ⚠️ **Token é senha.** Nunca cole o token em chat, commit ou screenshot.
> Se vazar, no BotFather use `/revoke` e gere outro. O `.env` já está no
> `.gitignore` e com permissão `600`.

Verifique e rode:

```bash
./bot.sh --check     # dependências + valida o token no Telegram
./bot.sh             # fica rodando (Ctrl+C para parar)
```

Opcional — **trave o bot só para você:** com o bot rodando, mande `/id` no
privado, coloque o número em `ALLOWED_CHAT_IDS=` no `.env` e reinicie.
Sem isso, qualquer pessoa que encontrar o `@B16MusicBOT` pode mandar links
e gastar sua internet/banda.

Para deixar rodando em segundo plano:

```bash
nohup ./bot.sh >> data/bot.log 2>&1 &    # volta: pkill -f bot.sh
```

## Configuração (`.env`)

| Variável | Padrão | Efeito |
|---|---|---|
| `BOT_TOKEN` | — | Token do BotFather (obrigatório) |
| `ALLOWED_CHAT_IDS` | *(vazio)* | chat_ids separados por vírgula; vazio = aberto |
| `COOKIES_FILE` | *(vazio)* | `cookies.txt` exportado do seu navegador (sites com login/idade); nunca commitar |
| `MAX_PLAYLIST_ITEMS` | `10` | teto de itens por playlist |
| `OPUS_BITRATE` | `0` | `0` = melhor qualidade (VBR máx.); ex.: `128K` = arquivos menores |
| `MAX_OUTPUT_MB` | `48` | pula arquivos acima disso (limite da nuvem do Telegram ≈ 50 MB) |

## Limitações honestas

- **~50 MB por arquivo**: limite da API em nuvem do Telegram para bots.
  Na melhor qualidade os arquivos ficam maiores que em 128K, então áudios
  longos (sets/podcasts) podem estourar o teto — nesse caso, baixe em partes
  ou troque `OPUS_BITRATE` para `128K`.
- **Uma coisa por vez**: o bot é sequencial (polling). Playlist de 10 leva
  10× o tempo de um download. Updates ficam enfileirados no Telegram.
- **Enquanto o PC estiver desligado, o bot está offline** (é o preço de rodar local).
- Links privados, removidos ou com restrição regional são recusados pelo YouTube.
- O `yt-dlp` envelhece rápido: se os downloads começarem a falhar, rode
  `./install.sh` de novo para atualizar.

## Problemas comuns

| Sintoma | Correção |
|---|---|
| `[FALTA] ffmpeg/jq` no `--check` | `./install.sh` |
| `Token recusado` | gere token novo (`/revoke` no BotFather) e atualize o `.env` |
| Download falha do nada | `./install.sh` (atualiza o `yt-dlp`), olhe `data/bot.log` |
| Bot não responde | ele está rodando? `./bot.sh --check` e `ps aux \| grep bot.sh` |
| Duplicou envios após reiniciar | normal se caiu no meio de um download; offset em `data/offset` |

## Testes

```bash
./tests/test_urls.sh    # extração e validação de URLs, allowlist
```

## Nota

Baixe apenas conteúdo que você tem direito de baixar (seus vídeos, domínio
público, etc.). O bot apenas executa o que você pede.
