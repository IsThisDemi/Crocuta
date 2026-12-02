#ifndef FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_
#define FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <sapi.h>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace speech_to_text_windows {

class SpeechToTextWindowsPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar);

  SpeechToTextWindowsPlugin();
  virtual ~SpeechToTextWindowsPlugin();

  SpeechToTextWindowsPlugin(const SpeechToTextWindowsPlugin&) = delete;
  SpeechToTextWindowsPlugin& operator=(const SpeechToTextWindowsPlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue> &method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void Initialize(const flutter::MethodCall<flutter::EncodableValue> &method_call,
                 std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Listen(const flutter::MethodCall<flutter::EncodableValue> &method_call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Stop(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Cancel(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void GetLocales(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Crocuta: SAPI's microphones and which one to use (see CROCUTA.md).
  void GetAudioInputs(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void SetAudioInput(const flutter::MethodCall<flutter::EncodableValue> &method_call,
                     std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  HRESULT CreateAudioInput(ISpAudio** audio);

  // Crocuta: the microphone's raw audio, for Whisper (see CROCUTA.md).
  void CaptureStart(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void CaptureRead(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void CaptureStop(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void EndCapture();

  void SendTextRecognition(const std::string& text, bool is_final = false);
  void SendError(const std::string& error);
  void SendStatus(const std::string& status);

  // Thread-safe dispatch helper for platform channel messages
  template<typename Callback>
  void DispatchToUIThread(Callback&& callback);

  // SAPI Speech Recognition objects
  ISpRecognizer* m_cpRecognizer;
  ISpRecoContext* m_cpRecoContext;
  ISpRecoGrammar* m_cpRecoGrammar;
  ISpAudio* m_cpAudio;

  // The SAPI token id of the chosen microphone; empty: the system's.
  std::wstring m_audioInputId;
  
  std::mutex m_mutex;
  bool m_initialized;
  bool m_listening;

  // Crocuta: the recording for Whisper. The thread reads the microphone and
  // accumulates in m_captured; Dart empties it with captureRead.
  std::thread m_captureThread;
  std::atomic<bool> m_capturing{false};
  std::mutex m_captureMutex;
  std::vector<uint8_t> m_captured;
  HRESULT m_captureError = S_OK;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> m_channel;
  flutter::PluginRegistrarWindows* m_registrar;
};

}  // namespace speech_to_text_windows

// C API for Flutter plugin registration
extern "C" __declspec(dllexport) void SpeechToTextWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

#endif  // FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_