#!/usr/bin/env bash
# Usage: record-after.sh <lesson folder>
# A recording workflow's after steps on a lesson's kept takes, in this order whatever order
# they're written in: narrate, join, normalize, chapters, captions, cut silence, thumbnail,
# description, open in, run. Each is
# named in OMV_STEPS, comma-separated. The takes are never changed: every step writes beside
# them, named after the folder, such as "03 Caching.mp4", ".srt" and " chapters.txt".
# OMV_LANGUAGE is the captions' language (en-US unless set), OMV_RUN a command given the
# folder and the joined video, OMV_OPEN_IN an app's name. narrate says each take's .notes in
# your cloned voice through clone-voice.sh, which reads OMV_VOICE_*. thumbnail takes a frame
# at OMV_THUMBNAIL_AT seconds, or a telling one from the first minutes; description writes
# OMV_DESCRIPTION_FOR's (youtube or udemy) text from the chapters and captions, its summary by
# OMV_DESCRIBE_WITH, a command given the prompt on stdin, when set. OMV_COURSE names the
# course. With OMV_PROGRESS set, prints progress<tab>step lines as it goes, such as "progress<tab>captions 2/5" for
# the bar, then one line for the notice.

set -uo pipefail

PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
HERE=$(cd "$(dirname "$0")" && pwd)
readonly HERE

folder=${1:-}
[ -d "$folder" ] || { echo "No lesson folder $folder" >&2; exit 1; }
folder=$(cd "$folder" && pwd)
lesson=$(basename "$folder")
steps=",${OMV_STEPS:-join},"
steps=${steps// /}
language=${OMV_LANGUAGE:-en-US}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

wants() { [[ $steps == *",$1,"* ]]; }
# Only Hammerspoon, which sets OMV_PROGRESS, reads them; by hand they'd be noise.
progress() { [ -z "${OMV_PROGRESS:-}" ] || printf 'progress\t%s\n' "$1"; }

# The kept takes in number order, one a line.
takes=()
while IFS= read -r name; do takes+=("$folder/$name"); done < <(
  cd "$HERE" && luajit -e '
    package.path = "./?.lua;" .. package.path
    local recording = require("recording")
    local names = {}
    for name in io.lines() do names[#names + 1] = name end
    for _, name in ipairs(recording.keptTakes(names)) do print(name) end' < <(ls -1 "$folder")
)
[ "${#takes[@]}" -gt 0 ] || { echo "No kept takes in $lesson" >&2; exit 1; }
done_steps=()

need() {
  command -v "$1" >/dev/null 2>&1 && return 0
  echo "$2 needs $1: brew install ${3:-$1}" >&2
  exit 1
}

duration() {
  ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$1" 2>/dev/null || echo 0
}

if wants narrate; then
  narrated=0
  index=0
  for take in "${takes[@]}"; do
    index=$((index + 1))
    progress "narrate $index/${#takes[@]}"
    notes=${take%.*}.notes
    # A take narrated already has its original in originals/.
    if [ ! -s "$notes" ] || [ -f "$folder/originals/$(basename "$take")" ]; then continue; fi
    "$HERE/clone-voice.sh" narrate "$take" "$notes" >/dev/null || exit 1
    narrated=$((narrated + 1))
  done
  [ "$narrated" -eq 0 ] || done_steps+=("narrated $narrated takes")
fi

extension=${takes[0]##*.}
joined="$folder/$lesson.$extension"

# The takes, each with its length and marks file, for chapters and captions.
: > "$work/takes"
for take in "${takes[@]}"; do
  printf '%s\t%s\t\n' "$(duration "$take")" "${take%.*}.marks" >> "$work/takes"
done

if wants join; then
  need ffmpeg "Joining takes"
  progress "join"
  for take in "${takes[@]}"; do
    [ "${take##*.}" = "$extension" ] || { echo "Takes have different kinds of file (.$extension and .${take##*.}); join them in an editor" >&2; exit 1; }
  done
  (cd "$HERE" && luajit -e '
    package.path = "./?.lua;" .. package.path
    local files = {}
    for line in io.lines() do files[#files + 1] = line end
    io.write(require("recording").concatList(files))') < <(printf '%s\n' "${takes[@]}") > "$work/list"
  ffmpeg -nostdin -v error -y -f concat -safe 0 -i "$work/list" -map 0 -c copy "$work/joined.$extension" \
    || { echo "ffmpeg couldn't join the takes" >&2; exit 1; }
  mv "$work/joined.$extension" "$joined"
  done_steps+=("joined ${#takes[@]} takes")
fi

if wants normalize; then
  need ffmpeg "Normalizing"
  progress "normalize"
  [ -f "$joined" ] || { echo "normalize works on the joined video; add join before it" >&2; exit 1; }
  ffmpeg -nostdin -v error -y -i "$joined" -map 0 -c copy -c:a aac -b:a 192k -af loudnorm=I=-16:TP=-1.5:LRA=11 "$work/loud.$extension" \
    && mv "$work/loud.$extension" "$joined" && done_steps+=("normalized")
fi

if wants chapters; then
  progress "chapters"
  (cd "$HERE" && luajit recording.lua chapters "$work/takes") > "$folder/$lesson chapters.txt"
  if [ -f "$joined" ] && command -v ffmpeg >/dev/null 2>&1; then
    (cd "$HERE" && luajit recording.lua ffmetadata "$work/takes") > "$work/chapters.meta"
    ffmpeg -nostdin -v error -y -i "$joined" -i "$work/chapters.meta" -map 0 -map_metadata 1 -map_chapters 1 -c copy "$work/chaptered.$extension" \
      && mv "$work/chaptered.$extension" "$joined"
  fi
  done_steps+=("chapters")
fi

if wants captions; then
  need ffmpeg "Captions"
  arguments=()
  offset=0
  index=0
  for take in "${takes[@]}"; do
    index=$((index + 1))
    progress "captions $index/${#takes[@]}"
    ffmpeg -nostdin -v error -y -i "$take" -vn -ac 1 -ar 16000 "$work/audio-$index.wav" || continue
    "$HERE/dictate.sh" file "$work/audio-$index.wav" "$language" > "$work/segments-$index" 2>/dev/null \
      || { echo "Couldn't caption $(basename "$take"); is $language's speech model there? omv's Dictation card gets it" >&2; exit 1; }
    arguments+=("$work/segments-$index" "$offset")
    offset=$(awk -v a="$offset" -v b="$(duration "$take")" 'BEGIN { printf "%.3f", a + b }')
  done
  (cd "$HERE" && luajit recording.lua srt "${arguments[@]}") > "$folder/$lesson.srt"
  done_steps+=("captions")
fi

if wants cutsilence; then
  progress "cut silence"
  if command -v auto-editor >/dev/null 2>&1; then
    source_file=$joined
    [ -f "$source_file" ] || source_file=${takes[0]}
    auto-editor "$source_file" --no-open -o "$folder/$lesson cut.$extension" >/dev/null 2>&1 \
      && done_steps+=("silence cut") || echo "auto-editor couldn't cut the silences" >&2
  else
    echo "cut silence needs auto-editor: pipx install auto-editor" >&2
  fi
fi

if wants thumbnail; then
  need ffmpeg "Thumbnails"
  progress "thumbnail"
  source_file=$joined
  [ -f "$source_file" ] || source_file=${takes[0]}
  thumbnail="$folder/$lesson thumbnail.jpg"
  if [ -n "${OMV_THUMBNAIL_AT:-}" ]; then
    ffmpeg -nostdin -v error -y -ss "$OMV_THUMBNAIL_AT" -i "$source_file" -frames:v 1 -vf "scale=1280:-2" -q:v 2 "$thumbnail"
  else
    # ffmpeg's thumbnail filter picks the frame most like the others in each batch: one that
    # shows the lesson, not a fade or a blink. Only the first minutes are read.
    ffmpeg -nostdin -v error -y -ss 3 -t 180 -i "$source_file" -vf "thumbnail=120,scale=1280:-2" -frames:v 1 -q:v 2 "$thumbnail"
  fi && [ -s "$thumbnail" ] && done_steps+=("thumbnail") || echo "ffmpeg couldn't take a thumbnail" >&2
fi

if wants description; then
  progress "description"
  # Run by hand, the course's settings come from the file.
  if [ -z "${OMV_DESCRIPTION_FOR:-}" ]; then
    { read -r file_course; read -r OMV_DESCRIPTION_FOR; read -r file_describe; } < <(cd "$HERE" && luajit recording.lua course)
    OMV_COURSE=${OMV_COURSE:-$file_course}
    OMV_DESCRIBE_WITH=${OMV_DESCRIBE_WITH:-${file_describe/#\~/$HOME}}
    export OMV_COURSE
  fi
  kind=${OMV_DESCRIPTION_FOR:-youtube}
  summary_file=""
  if [ -n "${OMV_DESCRIBE_WITH:-}" ] && [ -f "$folder/$lesson.srt" ]; then
    (cd "$HERE" && luajit recording.lua prompt "$kind" "$lesson" "$folder/$lesson.srt") \
      | /bin/sh -c "$OMV_DESCRIBE_WITH" > "$work/summary" 2>/dev/null \
      && [ -s "$work/summary" ] && summary_file="$work/summary" \
      || echo "describe with failed; the description starts with the lesson's first sentences" >&2
  fi
  (cd "$HERE" && luajit recording.lua description "$kind" "$lesson" "$folder/$lesson chapters.txt" "$folder/$lesson.srt" ${summary_file:+"$summary_file"}) \
    > "$folder/$lesson description.txt"
  done_steps+=("description")
fi

if wants openin && [ -n "${OMV_OPEN_IN:-}" ]; then
  target=$joined
  [ -f "$target" ] || target=$folder
  open -a "$OMV_OPEN_IN" "$target" && done_steps+=("opened in $OMV_OPEN_IN")
fi

if wants run && [ -n "${OMV_RUN:-}" ]; then
  if /bin/sh -c "$OMV_RUN \"\$1\" \"\$2\"" sh "$folder" "$joined"; then done_steps+=("ran your step")
  else echo "Your run step failed" >&2; exit 1; fi
fi

if [ "${#done_steps[@]}" -eq 0 ]; then
  echo "$lesson: nothing to do"
else
  (IFS=,; echo "$lesson: ${done_steps[*]}" | sed 's/,/, /g')
fi
