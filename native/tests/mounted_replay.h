#pragma once
#ifdef __cplusplus
extern "C" {
#endif
int moxi_replay_capture(const char *);
int moxi_replay_mounted_press(void *, int);
int moxi_replay_mounted_seek(void *, int, double);
int moxi_replay_mounted_continuous(void *, int);
int moxi_replay_mounted_selection(void *, int, int, int);
int moxi_replay_mounted_text(void *, int, const char *);
int moxi_replay_window_shortcut(const char *);
#ifdef __cplusplus
}
#endif
