// Replays the actual mounted controls in the test build.
extern "C" {
int moxi_replay_capture(const char *);
int moxi_replay_mounted_press(void *, int);
int moxi_replay_mounted_seek(void *, int, double);
int moxi_replay_mounted_continuous(void *, int);
int moxi_replay_mounted_selection(void *, int, int, int);
int moxi_replay_mounted_text(void *, int, const char *);
int moxi_replay_window_shortcut(const char *);
}
static void require(bool ok, const char *claim) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", claim);
    std::exit(1);
  }
}
static void press(Studio *v, Control control) {
  require(moxi_replay_mounted_press(v->controls, control),
          "native control enabled");
}
static void setTime(Studio *v, double time) {
  require(moxi_replay_mounted_seek(v->controls, Seek, time),
          "native slider enabled");
}
static void shortcut(Studio *, const char *key) {
  require(moxi_replay_window_shortcut(key), "keyboard shortcut delivered");
}
static void capture(Studio *, const std::string &directory, const char *name) {
  require(moxi_replay_capture((directory + "/" + name).c_str()), "capture PNG");
}
// Force one elapsed second so each near-end pump hits the route boundary.
static void checkInterruptions(Studio *v) {
  press(v, East);
  press(v, Later);
  auto edited = v->session;
  for (auto route : {Path::North, Path::South}) {
    double end = route == Path::North ? 14 : 10;
    require(v->session.route == route, "expected visitor");
    setTime(v, 0);
    press(v, Play);
    setTime(v, 3.25);
    v->pump();
    require(!v->playing && v->session.time == 3.25,
            "manual scrub holds its destination across a playback tick");
    setTime(v, end - .25);
    press(v, Play);
    v->tick -= std::chrono::seconds(1);
    v->pump();
    require(!v->playing && v->session.time == end &&
                eye(route, end) == Vec3{3, 1, route == Path::North ? 2. : -2.},
            "playback stops at the exact visitor endpoint");
    press(v, Play);
    require(v->playing && v->session.time == 0, "restart at route start");
    press(v, SwitchRoute);
    require(!v->playing && v->session.time == 0, "switch interrupts restart");
    press(v, SwitchRoute);
    setTime(v, end);
    press(v, SwitchRoute);
    require(v->session.time == 10 && v->session.history == edited.history &&
                v->session.score == edited.score,
            "switch clamps only the cursor and preserves both edits");
  }
  press(v, Undo);
  require(v->session.score == Score{1, 6} && v->session.time == 10,
          "mixed scrubs preserve lighting undo");
  setTime(v, 7);
  press(v, Undo);
  require(v->session.score == Score{} && v->session.history.empty() &&
              v->session.time == 7 && v->session.route == Path::North,
          "second undo restores partition without moving the visitor");
}
static void replay(Studio *v, const std::string &dir) {
  auto sight = [&] {
    return visible(v->session.score, v->session.route, v->session.time);
  };
  require(sight() && light(v->session.score, 7) == .75, "initial north reveal");
  capture(v, dir, "01-routes.png");
  press(v, East);
  require(!sight() && visible(v->session.score, Path::South, 7),
          "partition blocks only north at 7 s");
  capture(v, dir, "02-partition.png");
  press(v, Later);
  require(!sight() && light(v->session.score, 7) == 1,
          "cue edit changes intensity while obscured");
  capture(v, dir, "03-peak.png");
  press(v, SwitchRoute);
  require(v->session.route == Path::South && v->session.time == 7 && sight() &&
              v->session.history.size() == 2 && v->session.score == Score{1, 7},
          "route comparison keeps shared cursor, score and history");
  capture(v, dir, "09-south.png");
  press(v, Undo);
  require(sight() && !visible(v->session.score, Path::North, 7) &&
              light(v->session.score, 7) == .75 &&
              v->session.history.size() == 1,
          "timing undo preserves spatial edit");
  capture(v, dir, "10-undo-light.png");
  press(v, Undo);
  require(sight() && v->session.score == Score{} && v->session.history.empty(),
          "undo restores both views");
  capture(v, dir, "04-undo.png");
  press(v, SwitchRoute);
  checkInterruptions(v);
  press(v, Restore);
  require(v->message == "Set a checkpoint first", "missing checkpoint handled");
  // Performed explanation: switch visitor, scrub, move partition, change cue,
  // explore space.
  press(v, SwitchRoute);
  setTime(v, 5);
  press(v, West);
  press(v, Save);
  StudioSession saved = v->session;
  press(v, Earlier);
  press(v, West);
  press(v, West);
  require(v->session.score.partition == -2 && v->session.history.size() == 3 &&
              v->message.find("rejected") != std::string::npos,
          "rejected spatial edit is atomic");
  capture(v, dir, "05-rejected.png");
  press(v, Restore);
  require(v->session.route == Path::South && v->session.time == 5 &&
              v->session.score == saved.score &&
              v->session.history == saved.history,
          "checkpoint restores authoring context and history");
  capture(v, dir, "06-restored.png");
  shortcut(v, "f");
  shortcut(v, "d");
  capture(v, dir, "07-definition.png");
  shortcut(v, "d");
  require(moxi_replay_mounted_selection(v->controls, Formula, 32, 37),
          "definition returns to selected formula text");
  capture(v, dir, "08-selection.png");
  press(v, Play);
  auto deadline = Clock::now() + std::chrono::seconds(1);
  while (v->session.time == 5 && Clock::now() < deadline)
    v->pump();
  require(v->session.time > 5, "native playback advances shared playhead");
  press(v, Play);
  require(!v->playing, "pause clears playback timer");
  require(!visible({}, Path::North, 0) && visible({}, Path::North, 14) &&
              !visible({}, Path::South, 0) && visible({}, Path::South, 10),
          "both routes enter hidden and leave visible");
  for (int peak = 2; peak <= 9; ++peak) {
    Score score{0, peak};
    require(light(score, peak - 2) == 0 && light(score, peak - 1) == .5 &&
                light(score, peak) == 1 && light(score, peak + 2) == .5 &&
                light(score, peak + 4) == 0,
            "envelope landmarks");
  }
  press(v, SwitchRoute);
  setTime(v, 12);
  require(v->session.route == Path::North && v->session.time == 12 &&
              eye(Path::South, v->session.time) == eye(Path::South, 10) &&
              light(v->session.score, v->session.time) == 0,
          "short route ends at 10 s while shared cue follows selected 12 s");
  capture(v, dir, "11-ended.png");
  puts("PASS: both endpoints, scrub interrupts playback, sightlines, cue landmarks, linked "
       "undo, rejection, checkpoint and keyboard focus");
}
static void checkPerformance(Studio *v, const std::string &dir) {
  auto seek = [&](double seconds) { setTime(v, seconds); };
  auto same = [](const StudioSession &a, const StudioSession &b) {
    return a.route == b.route && a.time == b.time && a.score == b.score &&
           a.history == b.history;
  };
  // A non-default origin with prior history makes a reset-to-default bug
  // observable.
  press(v, Earlier);
  press(v, Save);
  StudioSession original = v->session;
  shortcut(v, "1");
  press(v, SwitchRoute);
  seek(4);
  press(v, West);
  StudioSession third = v->session;
  press(v, Later);
  seek(5);
  seek(5); // No-op must not enter the path.
  StudioSession fifth = v->session;
  require(v->steps.size() == 5 && v->cursor == 5 &&
              !moxi_replay_mounted_continuous(v->controls, Seek),
          "five committed semantic actions");
  shortcut(v, "1");
  std::string authored = v->transcript;
  require(moxi_replay_mounted_text(v->controls, Transcript, authored.c_str()) &&
              authored.find("5. Set elapsed time to 5 s") != std::string::npos,
          "textual sequence");
  capture(v, dir, "01-authored.png");
  shortcut(v, "3");
  require(v->sequencePlaying && v->cursor == 1, "automatic play from origin");
  auto deadline = Clock::now() + std::chrono::seconds(4);
  while (v->cursor < 3 && Clock::now() < deadline)
    v->pump();
  shortcut(v, "4");
  require(v->mode == Mode::Exploring && !v->sequencePlaying && v->cursor == 3 &&
              same(v->session, third),
          "interrupt automatic playback after action three");
  std::string pathAtThree = v->transcript;
  press(v, Undo);
  press(v, SwitchRoute);
  seek(9);
  press(v, Earlier);
  press(v, East);
  require(
      v->session.history != third.history && v->session.score != third.score &&
          v->session.route != third.route && v->session.time != third.time &&
          moxi_replay_mounted_text(v->controls, Transcript,
                                   pathAtThree.c_str()),
      "exploration isolated");
  capture(v, dir, "02-exploring.png");
  shortcut(v, "4");
  require(v->mode == Mode::Stepping && same(v->session, third) &&
              v->cursor == 3 &&
              moxi_replay_mounted_text(v->controls, Transcript,
                                       pathAtThree.c_str()),
          "return restores complete prefix");
  capture(v, dir, "03-returned.png");
  shortcut(v, "2");
  require(v->cursor == 4 && v->session.score == fifth.score &&
              v->session.time == 4,
          "resume at authored lighting edit");
  shortcut(v, "2");
  require(v->mode == Mode::Studio && same(v->session, fifth) &&
              v->cursor == 5 && v->steps.size() == 5,
          "resume to authored endpoint and history");
  capture(v, dir, "04-resumed.png");
  press(v, Undo);
  require(v->session.score == third.score &&
              v->session.history == third.history &&
              v->session.route == Path::South && v->session.time == 5 &&
              light(v->session.score, 5) == 1 &&
              !visible(v->session.score, Path::South, 5),
          "undo lighting before geometry");
  capture(v, dir, "05-undo-light.png");
  press(v, Undo);
  require(v->session.score == original.score &&
              v->session.history == original.history &&
              visible(v->session.score, Path::South, 5),
          "undo partition preserves pre-recording history");
  capture(v, dir, "06-undo-partition.png");
  press(v, Restore);
  require(same(v->session, original), "manual checkpoint survives performance");
  shortcut(v, "3");
  require(v->sequencePlaying && v->cursor == 1, "restart timed playback");
  v->stepTime -= std::chrono::seconds(2);
  shortcut(v, "2");
  v->pump();
  require(v->cursor == 2 && !v->sequencePlaying && v->enabled(Branch) &&
              v->session.time == 4 && v->session.score == original.score,
          "manual step pauses a due timer before the partition edit");
  puts("PASS: record five, timed replay, interrupt, explore, return, step "
       "twice, ordered undo, manual checkpoint");
}
