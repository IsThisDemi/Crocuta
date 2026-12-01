#ifndef RUNNER_NOW_PLAYING_H_
#define RUNNER_NOW_PLAYING_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

// Il brano di adesso nei controlli multimediali di Windows (SMTC): il
// riquadro che compare col volume, i tasti multimediali della tastiera e
// delle cuffie. Il gemello di NowPlayingController.swift, sugli stessi
// canali: "crocuta/now_playing" (update, clear) e "crocuta/remote_commands"
// (play, pause, toggle, next, previous, seek).
//
// I tasti arrivano da Windows su un altro thread: si passano alla finestra
// con PostMessage, e da li' a Dart sul thread giusto.
class NowPlaying {
 public:
  static constexpr UINT kMessage = WM_APP + 0x43;

  NowPlaying(flutter::BinaryMessenger* messenger, HWND window);
  ~NowPlaying();

  // Da FlutterWindow::MessageHandler: un tasto premuto, gia' sul thread
  // della finestra.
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
