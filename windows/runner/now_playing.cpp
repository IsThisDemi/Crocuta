#include "now_playing.h"

#include <flutter/standard_method_codec.h>
#include <unknwn.h>
#include <SystemMediaTransportControlsInterop.h>
#include <winrt/base.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>

#include <chrono>
#include <cstdint>

namespace {

namespace wm = winrt::Windows::Media;
using winrt::Windows::Foundation::TimeSpan;

enum Command : WPARAM {
  kPlay = 1,
  kPause,
  kToggle,
  kNext,
  kPrevious,
  kSeek,
};

std::string StringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  if (auto s = std::get_if<std::string>(&it->second)) return *s;
  return {};
}

double DoubleArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return 0;
  if (auto d = std::get_if<double>(&it->second)) return *d;
  if (auto i = std::get_if<int32_t>(&it->second)) return *i;
  if (auto l = std::get_if<int64_t>(&it->second)) return static_cast<double>(*l);
  return 0;
}

bool BoolArg(const flutter::EncodableMap& args, const char* key, bool fallback) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return fallback;
  if (auto b = std::get_if<bool>(&it->second)) return *b;
  return fallback;
}

TimeSpan Seconds(double s) {
  return std::chrono::duration_cast<TimeSpan>(
      std::chrono::duration<double>(s < 0 ? 0 : s));
}

}  // namespace

struct NowPlaying::State {
  wm::SystemMediaTransportControls smtc{nullptr};
  winrt::event_token buttons{};
  winrt::event_token seeks{};
  // Quello che c'e' gia' nel riquadro: si riscrive solo se cambia.
  std::string title, artist, artwork;
};

NowPlaying::NowPlaying(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), state_(std::make_unique<State>()) {
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  remote_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "crocuta/remote_commands", &codec);
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "crocuta/now_playing", &codec);

  try {
    auto interop = winrt::get_activation_factory<
        wm::SystemMediaTransportControls,
        ISystemMediaTransportControlsInterop>();
    winrt::check_hresult(interop->GetForWindow(
        window, winrt::guid_of<wm::SystemMediaTransportControls>(),
        winrt::put_abi(state_->smtc)));
    auto& smtc = state_->smtc;
    smtc.IsEnabled(false);
    smtc.IsPlayEnabled(true);
    smtc.IsPauseEnabled(true);
    smtc.IsNextEnabled(true);
    smtc.IsPreviousEnabled(true);
    smtc.IsStopEnabled(false);
    HWND target = window_;
    state_->buttons = smtc.ButtonPressed(
        [target](const wm::SystemMediaTransportControls&,
                 const wm::SystemMediaTransportControlsButtonPressedEventArgs&
                     args) {
          WPARAM command = 0;
          switch (args.Button()) {
            case wm::SystemMediaTransportControlsButton::Play:
              command = kPlay;
              break;
            case wm::SystemMediaTransportControlsButton::Pause:
            case wm::SystemMediaTransportControlsButton::Stop:
              command = kPause;
              break;
            case wm::SystemMediaTransportControlsButton::Next:
              command = kNext;
              break;
            case wm::SystemMediaTransportControlsButton::Previous:
              command = kPrevious;
              break;
            default:
              return;
          }
          PostMessage(target, kMessage, command, 0);
        });
    state_->seeks = smtc.PlaybackPositionChangeRequested(
        [target](const wm::SystemMediaTransportControls&,
                 const wm::PlaybackPositionChangeRequestedEventArgs& args) {
          const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                              args.RequestedPlaybackPosition())
                              .count();
          PostMessage(target, kMessage, kSeek, static_cast<LPARAM>(ms));
        });
  } catch (...) {
    // Windows senza SMTC (Server, versioni vecchie): l'app va lo stesso.
    state_->smtc = nullptr;
  }

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "update") {
          if (auto args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            Update(*args);
          }
          result->Success();
        } else if (call.method_name() == "clear") {
          Clear();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

NowPlaying::~NowPlaying() {
  channel_->SetMethodCallHandler(nullptr);
  if (state_->smtc) {
    try {
      state_->smtc.ButtonPressed(state_->buttons);
      state_->smtc.PlaybackPositionChangeRequested(state_->seeks);
      state_->smtc.IsEnabled(false);
    } catch (...) {
    }
  }
}

void NowPlaying::HandleMessage(WPARAM command, LPARAM value) {
  switch (command) {
    case kPlay:
      remote_->InvokeMethod("play", nullptr);
      break;
    case kPause:
      remote_->InvokeMethod("pause", nullptr);
      break;
    case kToggle:
      remote_->InvokeMethod("toggle", nullptr);
      break;
    case kNext:
      remote_->InvokeMethod("next", nullptr);
      break;
    case kPrevious:
      remote_->InvokeMethod("previous", nullptr);
      break;
    case kSeek: {
      flutter::EncodableMap args{
          {flutter::EncodableValue("position"),
           flutter::EncodableValue(static_cast<double>(value) / 1000.0)}};
      remote_->InvokeMethod(
          "seek", std::make_unique<flutter::EncodableValue>(std::move(args)));
      break;
    }
  }
}

void NowPlaying::Update(const flutter::EncodableMap& args) {
  auto& smtc = state_->smtc;
  if (!smtc) return;
  try {
    const bool playing = BoolArg(args, "playing", false);
    smtc.IsEnabled(true);
    smtc.IsNextEnabled(BoolArg(args, "hasNext", true));
    smtc.IsPreviousEnabled(BoolArg(args, "hasPrevious", true));
    smtc.PlaybackStatus(playing ? wm::MediaPlaybackStatus::Playing
                                : wm::MediaPlaybackStatus::Paused);

    const auto title = StringArg(args, "title");
    const auto artist = StringArg(args, "artist");
    const auto artwork = StringArg(args, "artworkUrl");
    if (title != state_->title || artist != state_->artist ||
        artwork != state_->artwork) {
      state_->title = title;
      state_->artist = artist;
      state_->artwork = artwork;
      auto updater = smtc.DisplayUpdater();
      updater.ClearAll();
      updater.Type(wm::MediaPlaybackType::Music);
      updater.AppMediaId(L"Crocuta");
      auto music = updater.MusicProperties();
      music.Title(winrt::to_hstring(title));
      music.Artist(winrt::to_hstring(artist));
      if (!artwork.empty()) {
        try {
          updater.Thumbnail(
              winrt::Windows::Storage::Streams::RandomAccessStreamReference::
                  CreateFromUri(winrt::Windows::Foundation::Uri(
                      winrt::to_hstring(artwork))));
        } catch (...) {
          // Un indirizzo che Windows non accetta: niente copertina.
        }
      }
      updater.Update();
    }

    const double duration = DoubleArg(args, "duration");
    if (duration > 0) {
      wm::SystemMediaTransportControlsTimelineProperties timeline;
      timeline.StartTime(Seconds(0));
      timeline.MinSeekTime(Seconds(0));
      timeline.EndTime(Seconds(duration));
      timeline.MaxSeekTime(Seconds(duration));
      timeline.Position(Seconds(DoubleArg(args, "position")));
      smtc.UpdateTimelineProperties(timeline);
    }
  } catch (...) {
  }
}

void NowPlaying::Clear() {
  auto& smtc = state_->smtc;
  if (!smtc) return;
  try {
    state_->title.clear();
    state_->artist.clear();
    state_->artwork.clear();
    smtc.PlaybackStatus(wm::MediaPlaybackStatus::Closed);
    smtc.DisplayUpdater().ClearAll();
    smtc.DisplayUpdater().Update();
    smtc.IsEnabled(false);
  } catch (...) {
  }
}
