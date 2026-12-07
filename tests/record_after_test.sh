#!/usr/bin/env bash
# Behavior of a recording workflow's after steps: joining kept takes, chapters, captions and
# your own step, with ffmpeg, ffprobe and the speech helper stubbed.

source "$(dirname "$0")/lib.sh"

readonly AFTER=$REPO_DIR/config/hammerspoon/record-after.sh

# ffmpeg writes its last argument and logs its arguments; ffprobe says each take is 10.5
# seconds; swiftc "builds" the speech helper as a script that prints two segments.
stub_media_tools() {
  own_stub ffmpeg
  cat > "$STUB_DIR/ffmpeg" <<STUB
#!/bin/sh
echo "ffmpeg \$*" >> "$CALL_LOG"
for argument; do case \$argument in *.meta|*/list) cp "\$argument" "$SANDBOX/\${argument##*/}.seen" ;; esac; done
for last; do :; done
echo video > "\$last"
STUB
  own_stub ffprobe
  printf '#!/bin/sh\necho 10.5\n' > "$STUB_DIR/ffprobe"
  own_stub swiftc
  cat > "$STUB_DIR/swiftc" <<STUB
#!/bin/sh
for last; do :; done
printf '#!/bin/sh\necho "dictate \$*" >> "$CALL_LOG"\nprintf "segment\\\\t0.000\\\\t2.000\\\\tHello there\\\\n"\n' > "\$last"
chmod +x "\$last"
STUB
  chmod +x "$STUB_DIR/ffmpeg" "$STUB_DIR/ffprobe" "$STUB_DIR/swiftc"
  LESSON=$HOME_DIR/Course/03\ Caching
  mkdir -p "$LESSON/scrapped"
  echo a > "$LESSON/take-02.mov"
  echo b > "$LESSON/take-01.mov"
  echo c > "$LESSON/scrapped/take-03.mov"
  printf '3.00\tmark\tWhy cache\n5.00\tretake\t\n' > "$LESSON/take-02.marks"
}

after() {
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS="$1" "$AFTER" "$LESSON"
}

joins_kept_takes_in_order() {
  stub_media_tools
  after join > "$SANDBOX/out"
  [ -f "$LESSON/03 Caching.mov" ] || fail "no joined video"
  grep -q "take-01.mov" "$SANDBOX/list.seen" || fail "no list"
  [ "$(grep -c "^file" "$SANDBOX/list.seen")" = 2 ] || fail "scrapped take joined: $(cat "$SANDBOX/list.seen")"
  head -1 "$SANDBOX/list.seen" | grep -q "take-01" || fail "wrong order"
  assert_called '^ffmpeg .*-c copy'
  grep -q "joined 2 takes" "$SANDBOX/out" || fail "said: $(cat "$SANDBOX/out")"
}

writes_chapters_from_takes_and_marks() {
  stub_media_tools
  after join,chapters > /dev/null
  chapters=$(cat "$LESSON/03 Caching chapters.txt")
  [ "$chapters" = $'00:00 Part 1\n00:10 Part 2\n00:13 Why cache' ] || fail "chapters: $chapters"
  grep -q "START=13500" "$SANDBOX/chapters.meta.seen" || fail "no chapter in the video's metadata"
  assert_called '^ffmpeg .*-map_chapters 1'
}

captions_each_take_moved_by_the_ones_before() {
  stub_media_tools
  OMV_LANGUAGE=tr-TR after captions > /dev/null
  srt=$(cat "$LESSON/03 Caching.srt")
  [[ $srt == *"00:00:10,500 --> 00:00:12,500"* ]] || fail "second take not moved: $srt"
  assert_called '^dictate file .*audio-1.wav en-US|^dictate file .*audio-1.wav tr-TR'
}

runs_your_own_step_with_the_folder() {
  stub_media_tools
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS=join,run \
    OMV_RUN="echo ran >> '$CALL_LOG'; echo" "$AFTER" "$LESSON" > /dev/null
  assert_called '^ran$'
}

fails_without_kept_takes() {
  stub_media_tools
  rm "$LESSON"/take-*.mov
  assert_exit_nonzero after join
}

refuses_to_normalize_without_joining() {
  stub_media_tools
  assert_exit_nonzero after normalize
}

takes_a_thumbnail_from_the_first_minutes() {
  stub_media_tools
  after join,thumbnail > "$SANDBOX/out"
  [ -s "$LESSON/03 Caching thumbnail.jpg" ] || fail "no thumbnail"
  assert_called '^ffmpeg .*thumbnail=120'
}

takes_the_thumbnail_where_asked() {
  stub_media_tools
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS=join,thumbnail \
    OMV_THUMBNAIL_AT=125 "$AFTER" "$LESSON" > /dev/null
  assert_called '^ffmpeg .*-ss 125 '
}

writes_a_description_from_chapters_and_captions() {
  stub_media_tools
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS=join,chapters,captions,description \
    OMV_COURSE=Architecture "$AFTER" "$LESSON" > "$SANDBOX/out"
  description=$(cat "$LESSON/03 Caching description.txt")
  [[ $description == "Caching | Architecture"* ]] || fail "description: $description"
  grep -q "description" "$SANDBOX/out" || fail "said: $(cat "$SANDBOX/out")"
}

asks_your_command_for_the_summary() {
  stub_media_tools
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS=captions,description \
    OMV_DESCRIPTION_FOR=udemy OMV_DESCRIBE_WITH="grep -q 'Udemy lecture' && echo 'A lesson on caches.'" "$AFTER" "$LESSON" > /dev/null
  description=$(cat "$LESSON/03 Caching description.txt")
  [ "$description" = "A lesson on caches." ] || fail "description: $description"
}

tells_its_progress_only_when_asked() {
  stub_media_tools
  after join,captions > "$SANDBOX/quiet"
  grep -q "^progress" "$SANDBOX/quiet" && fail "progress printed by hand: $(cat "$SANDBOX/quiet")"
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_STEPS=join,captions OMV_PROGRESS=1 \
    "$AFTER" "$LESSON" > "$SANDBOX/told"
  grep -q "^progress	join$" "$SANDBOX/told" || fail "no join progress: $(cat "$SANDBOX/told")"
  grep -q "^progress	captions 2/2$" "$SANDBOX/told" || fail "no captions progress: $(cat "$SANDBOX/told")"
  tail -1 "$SANDBOX/told" | grep -q "joined 2 takes" || fail "the notice isn't last: $(tail -1 "$SANDBOX/told")"
}

run_case 'should join the kept takes in number order, leaving scrapped ones out' joins_kept_takes_in_order
run_case 'should write chapters from the takes and their marks, without retakes' writes_chapters_from_takes_and_marks
run_case "should caption each take moved by the takes before it" captions_each_take_moved_by_the_ones_before
run_case 'should run your own step' runs_your_own_step_with_the_folder
run_case 'should fail without kept takes' fails_without_kept_takes
run_case 'should refuse to normalize a video it did not join' refuses_to_normalize_without_joining
run_case 'should take a thumbnail from the first minutes' takes_a_thumbnail_from_the_first_minutes
run_case 'should take the thumbnail at thumbnail at' takes_the_thumbnail_where_asked
run_case 'should write a description from the chapters and captions' writes_a_description_from_chapters_and_captions
run_case 'should ask describe with for the summary' asks_your_command_for_the_summary
run_case 'should tell its progress only when Hammerspoon asks' tells_its_progress_only_when_asked
finish
