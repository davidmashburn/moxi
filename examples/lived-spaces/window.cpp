#include "../../native/host_controls.h"
#include "scene.hpp"
#include <chrono>
#include <optional>
using namespace exhibition;

enum Control {
  SwitchRoute = 1,
  West,
  East,
  Earlier,
  Later,
  Undo,
  Seek,
  Save,
  Restore,
  FocusFormula,
  Define,
  Play,
  Record,
  Advance,
  Sequence,
  Branch,
  Formula,
  Transcript
};
enum class Mode { Studio, Recording, Stepping, Exploring };
struct Step {
  Control action;
  double seconds;
};
static std::string describe(Step step) {
  switch (step.action) {
  case SwitchRoute:
    return "Switch visitor route";
  case Seek:
    return std::format("Set elapsed time to {} s", step.seconds);
  case West:
    return "Move partition −1 m";
  case East:
    return "Move partition +1 m";
  case Earlier:
    return "Move lighting peak 1 s earlier";
  case Later:
    return "Move lighting peak 1 s later";
  case Undo:
    return "Undo last score edit";
  default:
    std::abort();
  }
}
using Clock = std::chrono::steady_clock;
struct Studio {
  StudioSession session, origin, returnPoint;
  std::optional<StudioSession> checkpoint;
  std::vector<Step> steps;
  std::string message, transcript;
  size_t cursor = 0;
  Mode mode = Mode::Studio;
  bool playing = false, sequencePlaying = false, definition = false;
  int start = 0, end = 0;
  Clock::time_point tick, stepTime;
  void *controls = nullptr;

  Studio() {
    controls = moxi_controls_create(
        [](void *context, int id, double value) {
          static_cast<Studio *>(context)->act(static_cast<Control>(id), value);
        },
        this);
    auto button = [&](Control id, const char *name, float x, float y,
                      float width = 0, const char *key = "") {
      moxi_controls_button(controls, id, name, x, y, width, key);
    };
    button(SwitchRoute, "Switch route", 22, 364);
    button(West, "Partition −1 m", 145, 364);
    button(East, "Partition +1 m", 283, 364);
    button(Earlier, "Peak earlier", 528, 364);
    button(Later, "Peak later", 644, 364);
    button(Undo, "Undo edit", 760, 364);
    moxi_controls_slider(controls, Seek, "Elapsed seconds", 95, 426, 395, 24);
    button(Save, "Set checkpoint", 525, 421);
    button(Restore, "Restore checkpoint", 665, 421);
    moxi_controls_document(controls, Formula, "Cue formula", 25, 488, 380, 40,
                           0);
    button(FocusFormula, "Inspect cue formula", 1065, 55, 0, "f");
    button(Define, "Define width", 414, 484, 157, "d");
    button(Play, "Play", 25, 452, 82);
    button(Record, "Record new", 22, 568, 151, "1");
    button(Advance, "Step", 180, 568, 100, "2");
    button(Sequence, "Play sequence", 287, 568, 151, "3");
    button(Branch, "Explore", 460, 568, 151, "4");
    moxi_controls_document(controls, Transcript, "Authored steps", 25, 608,
                           1210, 92, 1);
    showSteps();
    refresh();
  }
  ~Studio() { moxi_controls_destroy(controls); }
  void showSteps() {
    transcript.clear();
    for (size_t i = 0; i < steps.size(); ++i)
      transcript +=
          std::format("{}{} {}. {}", i ? "\n" : "",
                      i + 1 == cursor ? "▶" : "  ", i + 1, describe(steps[i]));
    if (steps.empty())
      transcript = "Choose Record new, perform actions in the studio, then "
                   "choose Finish.";
    moxi_controls_show_text(controls, Transcript, transcript.c_str());
    if (cursor)
      moxi_controls_scroll_line(controls, Transcript, int(cursor - 1));
  }
  bool enabled(Control id) const {
    switch (id) {
    case Save:
    case Restore:
      return mode == Mode::Studio;
    case Play:
      return mode == Mode::Studio || mode == Mode::Exploring;
    case Record:
      return mode != Mode::Exploring;
    case Advance:
    case Sequence:
      return mode != Mode::Recording && mode != Mode::Exploring &&
             !steps.empty();
    case Branch:
      return mode == Mode::Stepping || mode == Mode::Exploring;
    case FocusFormula:
    case Define:
      return true;
    default:
      return mode != Mode::Stepping;
    }
  }
  void refresh() {
    for (int i = SwitchRoute; i <= Branch; ++i)
      moxi_controls_enable(controls, i, enabled(static_cast<Control>(i)));
    moxi_controls_range(controls, Seek, duration(session.route), session.time,
                        mode != Mode::Recording);
    moxi_controls_title(controls, Record,
                        mode == Mode::Recording ? "Finish ⌘1"
                                                : "Record new ⌘1");
    moxi_controls_title(controls, Advance, "Step ⌘2");
    moxi_controls_title(controls, Sequence,
                        sequencePlaying ? "Pause steps ⌘3" : "Play steps ⌘3");
    moxi_controls_title(controls, Branch,
                        mode == Mode::Exploring ? "Return ⌘4" : "Explore ⌘4");
    moxi_controls_title(controls, Play, playing ? "Pause" : "Play");
    moxi_controls_title(controls, Define,
                        definition ? "Back to formula" : "Define width");
    moxi_controls_show_text(
        controls, Formula,
        definition ? "Width is 2 s during the rise and 4 s during the fall."
                   : "light = max(0, 1 − |t − peak| / width)");
    auto name = mode == Mode::Recording   ? "Recording"
                : mode == Mode::Exploring ? "Exploring"
                : mode == Mode::Stepping  ? "On path"
                                          : "Authored steps";
    Scene(moxi_controls_dark_appearance(controls))
        .paint(session, message,
               std::format("{} · {} / {}", name, cursor, steps.size()),
               moxi_controls_pixel_scale(controls));
  }
  bool apply(Step step) {
    Score next = session.score;
    switch (step.action) {
    case SwitchRoute:
      playing = false;
      session.route = session.route == Path::North ? Path::South : Path::North;
      session.time = std::min(session.time, double(duration(session.route)));
      return true;
    case Seek:
      playing = false;
      if (session.time == step.seconds)
        return false;
      session.time = step.seconds;
      return true;
    case West:
      --next.partition;
      break;
    case East:
      ++next.partition;
      break;
    case Earlier:
      --next.peak;
      break;
    case Later:
      ++next.peak;
      break;
    case Undo:
      if (session.undo()) {
        message = "Edit undone";
        return true;
      }
      message = "No edits to undo";
      return false;
    default:
      return false;
    }
    bool ok = session.edit(next);
    message = ok ? "Edit committed" : "Outside score range · edit rejected";
    return ok;
  }
  void advance() {
    if (mode == Mode::Studio) {
      playing = false;
      session = origin;
      cursor = 0;
      mode = Mode::Stepping;
    }
    message.clear();
    apply(steps.at(cursor++));
    if (cursor == steps.size()) {
      mode = Mode::Studio;
      sequencePlaying = false;
    }
    showSteps();
  }
  void act(Control id, double value) {
    if (!enabled(id))
      return;
    switch (id) {
    case SwitchRoute:
    case Seek:
    case West:
    case East:
    case Earlier:
    case Later:
    case Undo:
      message.clear();
      if (apply({id, value}) && mode == Mode::Recording) {
        steps.push_back({id, value});
        cursor = steps.size();
        showSteps();
      }
      break;
    case Save:
      checkpoint = session;
      message = "Checkpoint set";
      break;
    case Restore:
      if (checkpoint) {
        playing = false;
        session = *checkpoint;
      }
      message = checkpoint ? "Checkpoint restored" : "Set a checkpoint first";
      break;
    case FocusFormula:
      definition = false;
      refresh();
      moxi_controls_select(controls, Formula, 32, 37, 1);
      return;
    case Define:
      if (!definition)
        moxi_controls_selection(controls, Formula, &start, &end);
      definition = !definition;
      refresh();
      if (!definition)
        moxi_controls_select(controls, Formula, start, end, 1);
      return;
    case Play:
      playing = !playing;
      if (playing && session.time >= duration(session.route))
        session.time = 0;
      tick = Clock::now();
      break;
    case Record:
      playing = sequencePlaying = false;
      if (mode == Mode::Recording)
        mode = Mode::Studio;
      else {
        origin = session;
        steps.clear();
        mode = Mode::Recording;
      }
      cursor = 0;
      message.clear();
      showSteps();
      break;
    case Advance:
      sequencePlaying = false;
      advance();
      break;
    case Sequence:
      sequencePlaying = !sequencePlaying;
      if (sequencePlaying) {
        stepTime = Clock::now();
        advance();
      }
      break;
    case Branch:
      playing = sequencePlaying = false;
      if (mode == Mode::Stepping) {
        returnPoint = session;
        mode = Mode::Exploring;
      } else {
        session = returnPoint;
        mode = Mode::Stepping;
      }
      message.clear();
      break;
    default:
      break;
    }
    refresh();
  }
  void pump() {
    moxi_window_wait(playing ? .025 : sequencePlaying ? .04 : .1);
    while (moxi_window_poll_event()) {
    }
    auto now = Clock::now();
    if (playing) {
      session.time = std::min(
          double(duration(session.route)),
          session.time + std::chrono::duration<double>(now - tick).count());
      tick = now;
      if (session.time >= duration(session.route))
        playing = false;
      refresh();
    }
    if (sequencePlaying && now - stepTime >= std::chrono::seconds(1)) {
      stepTime = now;
      advance();
      refresh();
    }
  }
};

#ifdef MOXI_REPLAY
#include "replay.hpp"
#endif
int main(int argc, char **argv) {
  moxi_window_open("Lived spaces · Exhibition study", 1260, 714, 1260, 714,
                   1260, 714, 0, 0);
  {
    Studio studio;
#ifdef MOXI_REPLAY
    if (argc != 3)
      return 2;
    std::string option = argv[1];
    if (option == "--check")
      replay(&studio, argv[2]);
    else if (option == "--check-performance")
      checkPerformance(&studio, argv[2]);
    else
      return 2;
#else
    (void)argv;
    if (argc != 1)
      return 2;
    while (moxi_window_is_open())
      studio.pump();
#endif
  }
  moxi_window_close();
}
