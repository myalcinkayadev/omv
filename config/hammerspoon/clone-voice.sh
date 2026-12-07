#!/usr/bin/env bash
# Usage: clone-voice.sh install | remove | key | train <samples folder>
#        clone-voice.sh speak <text file> <out.wav>
#        clone-voice.sh fix <take> <start> <end> <text file>
#        clone-voice.sh narrate <take> <text file>
# Your own voice, cloned, for recordings. The engine is OMV_VOICE_ENGINE: chatterbox (on the
# Mac, ~/.local/share/omv/voice-clone, about 4 GB with its model), elevenlabs (ElevenLabs' API,
# its key in the Keychain as omv-elevenlabs) or personal-voice (macOS's Personal Voice).
# OMV_VOICE_LANGUAGE is the language, such as tr-TR; OMV_VOICE_ID an ElevenLabs voice to use
# instead of the one train made; OMV_VOICE_REFERENCE a clip of you for Chatterbox instead of
# the one train cut.
#   train   makes the voice from takes of you reading, recorded with omv record voice-sample:
#           ElevenLabs gets them all, Chatterbox keeps 12 clean seconds as its reference.
#   speak   says a text file's words in your voice.
#   fix     says the text in place of what the take says from start to end (seconds): the
#           take's original goes to originals/ beside it, and the take becomes the fixed one.
#   narrate makes the take's sound the text, said in your voice; a take shorter than the speech
#           holds its last frame.
# Only your own voice: train takes samples recorded live through omv, not files from elsewhere.

set -uo pipefail

PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
HERE=$(cd "$(dirname "$0")" && pwd)
readonly HERE
readonly CLONE_DIR=$HOME/.local/share/omv/voice-clone
readonly KEYCHAIN_SERVICE=omv-elevenlabs
readonly ELEVENLABS=https://api.elevenlabs.io/v1
engine=${OMV_VOICE_ENGINE:-chatterbox}
language=${OMV_VOICE_LANGUAGE:-en-US}

die() { echo "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 is missing: brew install ${2:-$1}"; }

code() { printf '%s' "${language%%-*}" | tr '[:upper:]' '[:lower:]'; }

elevenlabs_key() {
  security find-generic-password -s "$KEYCHAIN_SERVICE" -w 2>/dev/null \
    || die "No ElevenLabs key; omv record voice-key keeps one in the Keychain"
}

voice_id() {
  if [ -n "${OMV_VOICE_ID:-}" ]; then echo "$OMV_VOICE_ID"; return; fi
  cat "$CLONE_DIR/elevenlabs-voice-id" 2>/dev/null || die "No ElevenLabs voice yet; omv record voice-train makes it"
}

reference() {
  local clip=${OMV_VOICE_REFERENCE:-$CLONE_DIR/reference.wav}
  clip=${clip/#\~/$HOME}
  [ -f "$clip" ] || die "No reference clip yet; omv record voice-train cuts one from your samples"
  echo "$clip"
}

duration() {
  ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$1" 2>/dev/null || echo 0
}

install_clone() {
  need uv
  rm -f "$CLONE_DIR/ready"
  mkdir -p "$CLONE_DIR"
  uv venv -q --clear --python 3.11 "$CLONE_DIR/.venv" || return 1
  VIRTUAL_ENV="$CLONE_DIR/.venv" uv pip install -q chatterbox-tts || return 1
  "$CLONE_DIR/.venv/bin/python" "$HERE/clone.py" check >/dev/null || return 1
  : > "$CLONE_DIR/ready"
  echo "Chatterbox is ready"
}

# Keeps the ElevenLabs key in the login Keychain; security asks for it, so it never shows.
store_key() {
  echo "Paste your ElevenLabs API key when asked (it isn't shown):"
  security add-generic-password -U -s "$KEYCHAIN_SERVICE" -a omv -w || die "The key wasn't kept"
  echo "Kept in the Keychain as $KEYCHAIN_SERVICE"
}

# The kept takes in a samples folder, as 44.1 kHz mono WAV files in $work.
samples_to_wav() {
  local folder=$1 work=$2 take index=0
  for take in "$folder"/take-*.mov "$folder"/take-*.mp4; do
    [ -f "$take" ] || continue
    index=$((index + 1))
    ffmpeg -nostdin -v error -y -i "$take" -vn -ac 1 -ar 44100 -af loudnorm=I=-16:TP=-1.5 "$work/sample-$index.wav" || return 1
  done
  [ "$index" -gt 0 ] || die "No takes in $folder; record some with omv record voice-sample"
}

train() {
  local folder=${1:-$CLONE_DIR/samples} work
  need ffmpeg
  work=$(mktemp -d)
  samples_to_wav "$folder" "$work" || { rm -rf "$work"; die "ffmpeg couldn't read the samples"; }
  mkdir -p "$CLONE_DIR"
  case $engine in
    elevenlabs)
      need curl; need jq
      local key arguments=() sample answer id
      key=$(elevenlabs_key) || exit 1
      for sample in "$work"/sample-*.wav; do arguments+=(-F "files=@$sample"); done
      answer=$(curl -fsS -H "xi-api-key: $key" -F "name=omv $(whoami)" \
        -F "description=Made by omv from samples read aloud" "${arguments[@]}" "$ELEVENLABS/voices/add") \
        || { rm -rf "$work"; die "ElevenLabs refused the samples"; }
      id=$(printf '%s' "$answer" | jq -r '.voice_id // empty')
      [ -n "$id" ] || { rm -rf "$work"; die "ElevenLabs gave no voice id"; }
      echo "$id" > "$CLONE_DIR/elevenlabs-voice-id"
      echo "ElevenLabs voice $id is ready" ;;
    chatterbox)
      # 12 seconds from the first sample's middle, past any breath at its start.
      local first=$work/sample-1.wav start
      start=$(awk -v d="$(duration "$first")" 'BEGIN { s = (d - 12) / 2; if (s < 0) s = 0; printf "%.2f", s }')
      ffmpeg -nostdin -v error -y -ss "$start" -t 12 -i "$first" "$CLONE_DIR/reference.wav" || { rm -rf "$work"; die "Couldn't cut the reference"; }
      echo "Chatterbox's reference is ready: $CLONE_DIR/reference.wav" ;;
    personal-voice)
      echo "Personal Voice is made in System Settings > Accessibility > Personal Voice" ;;
    *) die "No voice engine named $engine" ;;
  esac
  rm -rf "$work"
}

# Says a text file's words in your voice into a WAV file.
speak() {
  local text=$1 out=$2 work
  [ -s "$text" ] || die "Nothing to say"
  need ffmpeg
  work=$(mktemp -d)
  case $engine in
    elevenlabs)
      need curl; need jq
      local key id
      key=$(elevenlabs_key) || exit 1
      id=$(voice_id) || exit 1
      jq -Rs '{ text: ., model_id: "eleven_multilingual_v2" }' < "$text" > "$work/body.json"
      curl -fsS -H "xi-api-key: $key" -H "Content-Type: application/json" --data @"$work/body.json" \
        "$ELEVENLABS/text-to-speech/$id?output_format=mp3_44100_128" -o "$work/speech.mp3" \
        || { rm -rf "$work"; die "ElevenLabs couldn't say it"; }
      ffmpeg -nostdin -v error -y -i "$work/speech.mp3" "$out" ;;
    chatterbox)
      [ -f "$CLONE_DIR/ready" ] || { rm -rf "$work"; die "Chatterbox isn't installed; omv record voice-install gets it"; }
      local clip
      clip=$(reference) || exit 1
      "$CLONE_DIR/.venv/bin/python" "$HERE/clone.py" speak "$clip" "$(code)" "$text" "$work/speech.wav" >/dev/null \
        || { rm -rf "$work"; die "Chatterbox couldn't say it in $(code)"; }
      ffmpeg -nostdin -v error -y -i "$work/speech.wav" "$out" ;;
    personal-voice)
      local helper=$HOME/.cache/omv/personal-voice
      if [ ! -x "$helper" ] || [ "$HERE/personal-voice.swift" -nt "$helper" ]; then
        mkdir -p "$(dirname "$helper")"
        swiftc -O "$HERE/personal-voice.swift" -o "$helper" >/dev/null 2>&1 || { rm -rf "$work"; die "Couldn't build the Personal Voice helper"; }
      fi
      "$helper" "$text" "$work/speech.caf" >/dev/null || { rm -rf "$work"; die "Personal Voice couldn't say it"; }
      ffmpeg -nostdin -v error -y -i "$work/speech.caf" "$out" ;;
    *) rm -rf "$work"; die "No voice engine named $engine" ;;
  esac
  local status=$?
  rm -rf "$work"
  return "$status"
}

# Moves take to originals/ beside it, once: a take fixed twice keeps its first original.
keep_original() {
  local take=$1 folder
  folder=$(dirname "$take")/originals
  mkdir -p "$folder"
  if [ -f "$folder/$(basename "$take")" ]; then
    rm -f "$take"
  else
    mv "$take" "$folder/$(basename "$take")"
  fi
  echo "$folder/$(basename "$take")"
}

fix() {
  local take=$1 start=$2 finish=$3 text=$4 work tempo natural filter original
  [ -f "$take" ] || die "No take $take"
  need ffmpeg
  work=$(mktemp -d)
  speak "$text" "$work/speech.wav" || { rm -rf "$work"; exit 1; }
  # luajit -e takes no arguments, so the numbers go in its environment.
  read -r tempo natural < <(cd "$HERE" && SPEECH=$(duration "$work/speech.wav") START=$start FINISH=$finish luajit -e '
    package.path = "./?.lua;" .. package.path
    local voice = require("voice")
    local tempo, natural = voice.tempo(tonumber(os.getenv("SPEECH")), tonumber(os.getenv("FINISH")) - tonumber(os.getenv("START")))
    print(string.format("%.4f", tempo), natural and "yes" or "no")')
  filter=$(cd "$HERE" && START=$start FINISH=$finish TEMPO=$tempo luajit -e '
    package.path = "./?.lua;" .. package.path
    io.write(require("voice").fixFilter(tonumber(os.getenv("START")), tonumber(os.getenv("FINISH")), tonumber(os.getenv("TEMPO"))))')
  local extension=${take##*.}
  ffmpeg -nostdin -v error -y -i "$take" -i "$work/speech.wav" -filter_complex "$filter" \
    -map 0:v? -map "[a]" -c:v copy -c:a aac -b:a 192k "$work/fixed.$extension" \
    || { rm -rf "$work"; die "ffmpeg couldn't lay the new words over the take"; }
  original=$(keep_original "$take")
  mv "$work/fixed.$extension" "$take"
  rm -rf "$work"
  if [ "$natural" = yes ]; then
    echo "Fixed $(basename "$take"); the original is in originals/"
  else
    echo "Fixed $(basename "$take"), sped up or slowed to fit; the original is in $original"
  fi
}

narrate() {
  local take=$1 text=$2 work speech video pad
  [ -f "$take" ] || die "No take $take"
  need ffmpeg
  work=$(mktemp -d)
  speak "$text" "$work/speech.wav" || { rm -rf "$work"; exit 1; }
  speech=$(duration "$work/speech.wav")
  video=$(duration "$take")
  pad=$(awk -v s="$speech" -v v="$video" 'BEGIN { p = s - v + 0.5; if (p < 0) p = 0; printf "%.3f", p }')
  local extension=${take##*.}
  if [ "$pad" = 0.000 ]; then
    ffmpeg -nostdin -v error -y -i "$take" -i "$work/speech.wav" -map 0:v -map 1:a -c:v copy -c:a aac -b:a 192k "$work/narrated.$extension"
  else
    ffmpeg -nostdin -v error -y -i "$take" -i "$work/speech.wav" -filter_complex "[0:v]tpad=stop_mode=clone:stop_duration=${pad}[v]" \
      -map "[v]" -map 1:a -c:v h264_videotoolbox -b:v 8M -c:a aac -b:a 192k "$work/narrated.$extension"
  fi || { rm -rf "$work"; die "ffmpeg couldn't narrate $(basename "$take")"; }
  keep_original "$take" >/dev/null
  mv "$work/narrated.$extension" "$take"
  rm -rf "$work"
  echo "Narrated $(basename "$take")"
}

case ${1:-} in
  install) install_clone || die "Chatterbox didn't install" ;;
  remove) rm -rf "$CLONE_DIR/.venv" "$CLONE_DIR/ready"; echo "Chatterbox removed; your samples and reference stay" ;;
  key) store_key ;;
  train) train "${2:-}" ;;
  speak) [ "$#" -eq 3 ] || die "usage: clone-voice.sh speak <text file> <out.wav>"; speak "$2" "$3" ;;
  fix) [ "$#" -eq 5 ] || die "usage: clone-voice.sh fix <take> <start> <end> <text file>"; fix "$2" "$3" "$4" "$5" ;;
  narrate) [ "$#" -eq 3 ] || die "usage: clone-voice.sh narrate <take> <text file>"; narrate "$2" "$3" ;;
  *) die "usage: clone-voice.sh install|remove|key|train|speak|fix|narrate" ;;
esac
