// Speaks text into a file with your Personal Voice, the one macOS makes in System Settings >
// Accessibility > Personal Voice. macOS asks once whether Hammerspoon may use it.
// Usage: personal-voice <text file> <out.caf>
// Prints "audio<tab>path", or "problem<tab>reason" and exits non-zero.

import AVFoundation
import Foundation

func emit(_ kind: String, _ value: String) {
  print(kind + "\t" + value)
  fflush(stdout)
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let text = try? String(contentsOfFile: arguments[1], encoding: .utf8) else {
  FileHandle.standardError.write("usage: personal-voice <text file> <out.caf>\n".data(using: .utf8)!)
  exit(2)
}

let synthesizer = AVSpeechSynthesizer()
let status = await withCheckedContinuation { continuation in
  AVSpeechSynthesizer.requestPersonalVoiceAuthorization { continuation.resume(returning: $0) }
}
guard status == .authorized else {
  emit("problem", "Personal Voice isn't allowed; System Settings > Accessibility > Personal Voice")
  exit(1)
}
guard let personal = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.voiceTraits.contains(.isPersonalVoice) }) else {
  emit("problem", "no Personal Voice on this Mac; make one in System Settings > Accessibility")
  exit(1)
}

let utterance = AVSpeechUtterance(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
utterance.voice = personal
let url = URL(fileURLWithPath: arguments[2])
var output: AVAudioFile?
let finished = DispatchSemaphore(value: 0)
synthesizer.write(utterance) { buffer in
  guard let pcm = buffer as? AVAudioPCMBuffer else { return }
  if pcm.frameLength == 0 {
    finished.signal()
    return
  }
  do {
    if output == nil { output = try AVAudioFile(forWriting: url, settings: pcm.format.settings) }
    try output?.write(from: pcm)
  } catch {
    emit("problem", error.localizedDescription)
    exit(1)
  }
}
_ = finished.wait(timeout: .now() + 300)
emit("audio", url.path)
