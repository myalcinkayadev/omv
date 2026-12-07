#!/usr/bin/env bash
# Runs the cloned voice tests: voice.lua with luajit, and clone-voice.sh with ffmpeg, ffprobe,
# curl and the Keychain stubbed. Nothing is sent anywhere.

source "$(dirname "$0")/lib.sh"

luajit "$REPO_DIR/tests/voice_test.lua" "$REPO_DIR" || failed=$((failed + 1))

readonly CLONE=$REPO_DIR/config/hammerspoon/clone-voice.sh

# ffmpeg writes its last argument and keeps its filter; ffprobe says the speech is 2 seconds;
# curl answers ElevenLabs with a voice id, or speech; security has a key.
stub_voice_tools() {
  own_stub ffmpeg
  cat > "$STUB_DIR/ffmpeg" <<STUB
#!/bin/sh
echo "ffmpeg \$*" >> "$CALL_LOG"
for last; do :; done
echo media > "\$last"
STUB
  own_stub ffprobe
  printf '#!/bin/sh\necho 2.0\n' > "$STUB_DIR/ffprobe"
  own_stub curl
  cat > "$STUB_DIR/curl" <<STUB
#!/bin/sh
echo "curl \$*" >> "$CALL_LOG"
case "\$*" in
  *voices/add*) echo '{"voice_id":"v123"}' ;;
  *text-to-speech*) while [ "\$#" -gt 0 ]; do [ "\$1" = -o ] && echo mp3 > "\$2"; shift; done ;;
esac
STUB
  own_stub security
  printf '#!/bin/sh\necho "security $*" >> "%s"\necho sk-test\n' "$CALL_LOG" > "$STUB_DIR/security"
  own_stub jq
  printf '#!/bin/sh\ncase "$*" in *voice_id*) echo v123 ;; *) echo "{\\"text\\":\\"x\\"}" ;; esac\n' > "$STUB_DIR/jq"
  chmod +x "$STUB_DIR"/ffmpeg "$STUB_DIR"/ffprobe "$STUB_DIR"/curl "$STUB_DIR"/security "$STUB_DIR"/jq
  LESSON=$HOME_DIR/Course/03
  mkdir -p "$LESSON"
  echo original > "$LESSON/take-01.mov"
  echo "Caches keep answers close." > "$SANDBOX/text"
}

voice() {
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_VOICE_ENGINE=elevenlabs \
    OMV_VOICE_LANGUAGE=tr-TR "$CLONE" "$@"
}

trains_elevenlabs_from_samples() {
  stub_voice_tools
  mkdir -p "$SANDBOX/samples"
  echo a > "$SANDBOX/samples/take-01.mov"
  echo b > "$SANDBOX/samples/take-02.mov"
  voice train "$SANDBOX/samples" > /dev/null
  assert_called '^curl .*xi-api-key: sk-test.*files=@.*sample-1.wav.*files=@.*sample-2.wav.*voices/add'
  [ "$(cat "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id")" = v123 ] || fail "no voice id kept"
}

speaks_with_the_kept_voice() {
  stub_voice_tools
  mkdir -p "$HOME_DIR/.local/share/omv/voice-clone"
  echo v9 > "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id"
  voice speak "$SANDBOX/text" "$SANDBOX/out.wav"
  assert_called '^curl .*text-to-speech/v9'
  [ -f "$SANDBOX/out.wav" ] || fail "no speech written"
}

fixes_a_take_keeping_its_original() {
  stub_voice_tools
  echo v9 | { mkdir -p "$HOME_DIR/.local/share/omv/voice-clone"; cat > "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id"; }
  voice fix "$LESSON/take-01.mov" 4.0 6.0 "$SANDBOX/text" > "$SANDBOX/out"
  [ "$(cat "$LESSON/originals/take-01.mov")" = original ] || fail "original not kept"
  [ "$(cat "$LESSON/take-01.mov")" = media ] || fail "take not replaced"
  assert_called "^ffmpeg .*between\(t,3.960,6.040\).*atempo=1.0000.*adelay=4000"
  grep -q "the original is in originals" "$SANDBOX/out" || fail "said: $(cat "$SANDBOX/out")"
}

keeps_the_first_original_when_fixed_twice() {
  stub_voice_tools
  echo v9 | { mkdir -p "$HOME_DIR/.local/share/omv/voice-clone"; cat > "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id"; }
  voice fix "$LESSON/take-01.mov" 4.0 6.0 "$SANDBOX/text" > /dev/null
  voice fix "$LESSON/take-01.mov" 1.0 2.0 "$SANDBOX/text" > /dev/null
  [ "$(cat "$LESSON/originals/take-01.mov")" = original ] || fail "first original lost"
}

refuses_without_a_key() {
  stub_voice_tools
  printf '#!/bin/sh\nexit 44\n' > "$STUB_DIR/security"
  echo v9 | { mkdir -p "$HOME_DIR/.local/share/omv/voice-clone"; cat > "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id"; }
  assert_exit_nonzero voice speak "$SANDBOX/text" "$SANDBOX/out.wav"
  assert_not_called '^curl'
}

refuses_chatterbox_before_install() {
  stub_voice_tools
  assert_exit_nonzero env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_VOICE_ENGINE=chatterbox \
    "$CLONE" speak "$SANDBOX/text" "$SANDBOX/out.wav"
}

narrates_a_take_from_its_notes_after_recording() {
  stub_voice_tools
  echo v9 | { mkdir -p "$HOME_DIR/.local/share/omv/voice-clone"; cat > "$HOME_DIR/.local/share/omv/voice-clone/elevenlabs-voice-id"; }
  echo "Caches keep answers close." > "$LESSON/take-01.notes"
  env -i HOME="$HOME_DIR" PATH="$STUB_DIR:$GUARD_DIR:/usr/bin:/bin" CALL_LOG="$CALL_LOG" OMV_VOICE_ENGINE=elevenlabs OMV_STEPS=narrate \
    "$REPO_DIR/config/hammerspoon/record-after.sh" "$LESSON" > "$SANDBOX/out"
  [ "$(cat "$LESSON/originals/take-01.mov")" = original ] || fail "original not kept"
  grep -q "narrated 1 takes" "$SANDBOX/out" || fail "said: $(cat "$SANDBOX/out")"
}

run_case 'should make an ElevenLabs voice from every sample take' trains_elevenlabs_from_samples
run_case 'should speak with the voice it made' speaks_with_the_kept_voice
run_case 'should fix a take where the words were, keeping its original' fixes_a_take_keeping_its_original
run_case 'should keep the first original when a take is fixed twice' keeps_the_first_original_when_fixed_twice
run_case 'should send nothing without a key in the Keychain' refuses_without_a_key
run_case "should refuse Chatterbox before it's installed" refuses_chatterbox_before_install
run_case "should narrate a take from its notes as an after step" narrates_a_take_from_its_notes_after_recording
finish
