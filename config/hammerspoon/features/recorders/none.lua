-- The none and app recorders: nothing is recorded by omv. none is for teaching live, with the
-- desk quiet and notes showing; app is for PowerPoint or Keynote recording themselves, with
-- omv setting up the desk and stage around them.

local recorder = { name = "none", extension = "mov" }

function recorder.prepare(_, done) done(true) end
function recorder.start(_, _, done) done(false, "this workflow's app records, not omv") end
function recorder.stop(done) done(nil) end
function recorder.isRecording() return false end
function recorder.scene() return false end
function recorder.mark() end
function recorder.leave() end

return recorder
