#ifndef RUNNER_NOW_PLAYING_H_
#define RUNNER_NOW_PLAYING_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

// The current track in the Windows media controls (SMTC): the panel that
// appears with the volume, the keyboard and headphone media keys. The twin
// of NowPlayingController.swift, on the same channels:
// "crocuta/now_playing" (update, clear) and "crocuta/remote_commands"
// (play, pause, toggle, next, previous, seek).
//
// The keys arrive from Windows on another thread: they are passed to the
// window with PostMessage, and from there to Dart on the right thread.
class NowPlaying {
 public:
  static constexpr UINT kMessage = WM_APP + 0x43;

  NowPlaying(flutter::BinaryMessenger* messenger, HWND window);
  ~NowPlaying();

  // From FlutterWindow::MessageHandler: a key pressed, already on the
  // window thread.
  void HandleMessage(WPARAM command, LPARAM value);

 private:
  struct State;

  void Update(const flutter::EncodableMap& args);
  void Clear();

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> remote_;
  std::unique_ptr<State> state_;
};

#endif  // RUNNER_NOW_PLAYING_H_
