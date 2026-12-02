#include "speech_to_text_windows_plugin.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <sapi.h>
#include <iostream>
#include <thread>
#include <string>
#include <chrono>
#include <functional>
#include <future>
#include <variant>

namespace speech_to_text_windows {

// Crocuta: from UTF-16 to UTF-8 and back, for the names and ids of the microphones.
static std::string ToUtf8(const wchar_t* text) {
  if (!text) return std::string();
  int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return std::string();
  std::string out(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, &out[0], size, nullptr, nullptr);
  return out;
}

static std::wstring FromUtf8(const std::string& text) {
  if (text.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
  if (size <= 1) return std::wstring();
  std::wstring out(size - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, &out[0], size);
  return out;
}

#define PARTIAL_RESULT 0
#define FINAL_RESULT 2

// Flutter version detection: Check if GetTaskRunner() is available
// This is a compile-time check to determine the dispatch method
#if defined(FLUTTER_VERSION_MAJOR) && defined(FLUTTER_VERSION_MINOR)
  #if (FLUTTER_VERSION_MAJOR > 3) || (FLUTTER_VERSION_MAJOR == 3 && FLUTTER_VERSION_MINOR >= 40)
    #define HAS_TASK_RUNNER 1
  #else
    #define HAS_TASK_RUNNER 0
  #endif
#else
  // Fallback: Try to detect by checking if GetTaskRunner() exists in the API
  // If the method exists, the linker will succeed; otherwise use fallback
  #ifdef __has_include
    #if __has_include(<flutter/task_runner.h>)
      #define HAS_TASK_RUNNER 1
    #else
      #define HAS_TASK_RUNNER 0
    #endif
  #else
    // Conservative fallback for older compilers
    #define HAS_TASK_RUNNER 0
  #endif
#endif

void SpeechToTextWindowsPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows *registrar) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "speech_to_text_windows",
          &flutter::StandardMethodCodec::GetInstance());

  auto plugin = std::make_unique<SpeechToTextWindowsPlugin>();
  plugin->m_channel = std::move(channel);
  plugin->m_registrar = registrar;
  
  plugin->m_channel->SetMethodCallHandler(
      [plugin_pointer = plugin.get()](const auto &call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result));
      });

  registrar->AddPlugin(std::move(plugin));
}

SpeechToTextWindowsPlugin::SpeechToTextWindowsPlugin() 
  : m_cpRecognizer(nullptr)
  , m_cpRecoContext(nullptr)
  , m_cpRecoGrammar(nullptr)
  , m_cpAudio(nullptr)
  , m_initialized(false)
  , m_listening(false) {
  std::cout << "SpeechToTextWindowsPlugin created" << std::endl;
  CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
}

SpeechToTextWindowsPlugin::~SpeechToTextWindowsPlugin() {
  std::cout << "SpeechToTextWindowsPlugin destroyed" << std::endl;
  
  EndCapture();

  std::lock_guard<std::mutex> lock(m_mutex);
  
  if (m_listening) {
    Stop(nullptr);
  }
  
  if (m_cpRecoGrammar) {
    m_cpRecoGrammar->Release();
    m_cpRecoGrammar = nullptr;
  }
  if (m_cpRecoContext) {
    m_cpRecoContext->Release();
    m_cpRecoContext = nullptr;
  }
  if (m_cpRecognizer) {
    m_cpRecognizer->Release();
    m_cpRecognizer = nullptr;
  }
  if (m_cpAudio) {
    m_cpAudio->Release();
    m_cpAudio = nullptr;
  }
  
  CoUninitialize();
}

// Template implementation for thread-safe dispatch to UI thread
// This method chooses the appropriate dispatch mechanism based on Flutter version
template<typename Callback>
void SpeechToTextWindowsPlugin::DispatchToUIThread(Callback&& callback) {
#if HAS_TASK_RUNNER
  // Flutter 3.40+: Use the official TaskRunner API
  // This is the recommended approach and eliminates threading warnings
  if (m_registrar) {
    std::cout << "[Dispatch] Using GetTaskRunner()->PostTask() (Flutter 3.40+)" << std::endl;
    m_registrar->GetTaskRunner()->PostTask(std::forward<Callback>(callback));
  } else {
    std::cout << "[Dispatch] Warning: Registrar not available, executing directly" << std::endl;
    callback();
  }
#else
  // Flutter < 3.40: Direct invocation (generates warning but works)
  // GetTaskRunner() is not available in older Flutter versions
  std::cout << "[Dispatch] Using direct call (Flutter < 3.40, threading warning expected)" << std::endl;
  callback();
#endif
}

void SpeechToTextWindowsPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  
  const std::string& method_name = method_call.method_name();
  std::cout << "Method called: " << method_name << std::endl;
  
  if (method_name == "hasPermission") {
    result->Success(flutter::EncodableValue(true));
  } else if (method_name == "initialize") {
    Initialize(method_call, std::move(result));
  } else if (method_name == "listen") {
    Listen(method_call, std::move(result));
  } else if (method_name == "stop") {
    Stop(std::move(result));
  } else if (method_name == "cancel") {
    Cancel(std::move(result));
  } else if (method_name == "locales") {
    GetLocales(std::move(result));
  } else if (method_name == "audioInputs") {
    GetAudioInputs(std::move(result));
  } else if (method_name == "setAudioInput") {
    SetAudioInput(method_call, std::move(result));
  } else if (method_name == "captureStart") {
    CaptureStart(std::move(result));
  } else if (method_name == "captureRead") {
    CaptureRead(std::move(result));
  } else if (method_name == "captureStop") {
    CaptureStop(std::move(result));
  } else {
    result->NotImplemented();
  }
}

void SpeechToTextWindowsPlugin::Initialize(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  
  std::lock_guard<std::mutex> lock(m_mutex);
  
  if (m_initialized) {
    std::cout << "Already initialized" << std::endl;
    result->Success(flutter::EncodableValue(true));
    return;
  }

  std::cout << "Initializing SAPI speech recognition..." << std::endl;

  try {
    HRESULT hr = S_OK;

    // Create a recognition engine
    hr = CoCreateInstance(CLSID_SpInprocRecognizer, NULL, CLSCTX_INPROC_SERVER, 
                         IID_ISpRecognizer, (void**)&m_cpRecognizer);
    if (FAILED(hr)) {
      std::cout << "Failed to create speech recognizer. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    // Crocuta: the microphone chosen in Settings, or the system one.
    hr = CreateAudioInput(&m_cpAudio);
    if (FAILED(hr)) {
      std::cout << "Failed to create audio input. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    // Set the audio input to our recognizer
    hr = m_cpRecognizer->SetInput(m_cpAudio, TRUE);
    if (FAILED(hr)) {
      std::cout << "Failed to set audio input. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    // Create a recognition context
    hr = m_cpRecognizer->CreateRecoContext(&m_cpRecoContext);
    if (FAILED(hr)) {
      std::cout << "Failed to create recognition context. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    // Crocuta: without asking, SAPI only sends the final result. We also
    // need the hypotheses (the text while speaking) and the start and end of
    // the sound.
    {
      const ULONGLONG interest = SPFEI(SPEI_RECOGNITION) |
                                 SPFEI(SPEI_HYPOTHESIS) |
                                 SPFEI(SPEI_SOUND_START) |
                                 SPFEI(SPEI_SOUND_END);
      hr = m_cpRecoContext->SetInterest(interest, interest);
      if (FAILED(hr)) {
        std::cout << "Failed to set event interest. HRESULT: " << std::hex << hr << std::endl;
      }
    }

    // Create a grammar
    hr = m_cpRecoContext->CreateGrammar(0, &m_cpRecoGrammar);
    if (FAILED(hr)) {
      std::cout << "Failed to create grammar. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    // Enable dictation grammar
    hr = m_cpRecoGrammar->LoadDictation(NULL, SPLO_STATIC);
    if (FAILED(hr)) {
      std::cout << "Failed to load dictation grammar. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    m_initialized = true;
    std::cout << "SAPI speech recognition initialized successfully!" << std::endl;
    result->Success(flutter::EncodableValue(true));

  } catch (...) {
    std::cout << "Exception during initialization" << std::endl;
    result->Success(flutter::EncodableValue(false));
  }
}

void SpeechToTextWindowsPlugin::Listen(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  
  std::lock_guard<std::mutex> lock(m_mutex);
  
  if (!m_initialized || !m_cpRecoGrammar) {
    std::cout << "Speech recognition not initialized" << std::endl;
    result->Error("NOT_INITIALIZED", "Speech recognition not initialized");
    return;
  }

  if (m_listening) {
    std::cout << "Already listening" << std::endl;
    result->Success(flutter::EncodableValue(true));
    return;
  }

  std::cout << "Starting speech recognition..." << std::endl;

  try {
    // Activate the grammar
    HRESULT hr = m_cpRecoGrammar->SetDictationState(SPRS_ACTIVE);
    if (FAILED(hr)) {
      std::cout << "Failed to activate dictation. HRESULT: " << std::hex << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }

    m_listening = true;
    SendStatus("listening");
    std::cout << "Speech recognition listening started!" << std::endl;
    result->Success(flutter::EncodableValue(true));

    // Start recognition thread
    std::thread([this]() {
      // Crocuta: COM must be initialized in every thread that uses it.
      CoInitializeEx(NULL, COINIT_MULTITHREADED);
      std::cout << "Recognition thread started" << std::endl;
      
      SPEVENT event;
      ULONG fetched = 0;
      
      while (m_listening && m_cpRecoContext) {
        HRESULT hr = m_cpRecoContext->GetEvents(1, &event, &fetched);
        
        if (SUCCEEDED(hr) && fetched > 0) {
          std::cout << "Speech event received. Event ID: " << event.eEventId << std::endl;
          
          switch (event.eEventId) {
            case SPEI_RECOGNITION: {
              std::cout << "SPEI_RECOGNITION event" << std::endl;
              ISpRecoResult* pResult = reinterpret_cast<ISpRecoResult*>(event.lParam);
              if (pResult) {
                LPWSTR pwszText;
                hr = pResult->GetText(SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, 
                                    TRUE, &pwszText, NULL);
                if (SUCCEEDED(hr) && pwszText) {
                  // Convert to UTF-8
                  int size = WideCharToMultiByte(CP_UTF8, 0, pwszText, -1, 
                                               nullptr, 0, nullptr, nullptr);
                  if (size > 0) {
                    std::string utf8Text(size - 1, '\0');
                    WideCharToMultiByte(CP_UTF8, 0, pwszText, -1, 
                                      &utf8Text[0], size, nullptr, nullptr);
                    
                    std::cout << "Recognized text: " << utf8Text << std::endl;
                    SendTextRecognition(utf8Text, true);
                  }
                  CoTaskMemFree(pwszText);
                }
                pResult->Release();
              }
              break;
            }
            case SPEI_HYPOTHESIS: {
              std::cout << "SPEI_HYPOTHESIS event" << std::endl;
              ISpRecoResult* pResult = reinterpret_cast<ISpRecoResult*>(event.lParam);
              if (pResult) {
                LPWSTR pwszText;
                hr = pResult->GetText(SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, 
                                    TRUE, &pwszText, NULL);
                if (SUCCEEDED(hr) && pwszText) {
                  // Convert to UTF-8
                  int size = WideCharToMultiByte(CP_UTF8, 0, pwszText, -1, 
                                               nullptr, 0, nullptr, nullptr);
                  if (size > 0) {
                    std::string utf8Text(size - 1, '\0');
                    WideCharToMultiByte(CP_UTF8, 0, pwszText, -1, 
                                      &utf8Text[0], size, nullptr, nullptr);
                    
                    std::cout << "Hypothesis text: " << utf8Text << std::endl;
                    SendTextRecognition(utf8Text, false);
                  }
                  CoTaskMemFree(pwszText);
                }
                pResult->Release();
              }
              break;
            }
            case SPEI_SOUND_START:
              std::cout << "Sound detected!" << std::endl;
              SendStatus("soundDetected");
              break;
            case SPEI_SOUND_END:
              std::cout << "Sound ended" << std::endl;
              SendStatus("soundEnded");
              break;
          }
        }
        
        Sleep(50); // Small delay to prevent busy waiting
      }
      
      std::cout << "Recognition thread ended" << std::endl;
      CoUninitialize();
    }).detach();

  } catch (...) {
    std::cout << "Exception during listen" << std::endl;
    result->Success(flutter::EncodableValue(false));
  }
}

void SpeechToTextWindowsPlugin::Stop(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  
  std::lock_guard<std::mutex> lock(m_mutex);
  
  if (m_listening && m_cpRecoGrammar) {
    std::cout << "Stopping speech recognition..." << std::endl;
    m_cpRecoGrammar->SetDictationState(SPRS_INACTIVE);
    m_listening = false;
    SendStatus("notListening");
    std::cout << "Speech recognition stopped" << std::endl;
  }
  
  if (result) {
    result->Success(flutter::EncodableValue(nullptr));
  }
}

void SpeechToTextWindowsPlugin::Cancel(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::cout << "Canceling speech recognition..." << std::endl;
  Stop(std::move(result));
}

void SpeechToTextWindowsPlugin::GetLocales(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  
  flutter::EncodableList locales;
  locales.push_back(flutter::EncodableValue("en-US:English (United States)"));
  locales.push_back(flutter::EncodableValue("en-GB:English (United Kingdom)"));
  
  result->Success(flutter::EncodableValue(locales));
}

// Crocuta: the chosen microphone, if still there; otherwise the system one.
HRESULT SpeechToTextWindowsPlugin::CreateAudioInput(ISpAudio** audio) {
  *audio = nullptr;
  if (!m_audioInputId.empty()) {
    ISpObjectToken* token = nullptr;
    HRESULT hr = CoCreateInstance(CLSID_SpObjectToken, NULL, CLSCTX_INPROC_SERVER,
                                  IID_ISpObjectToken, (void**)&token);
    if (SUCCEEDED(hr)) hr = token->SetId(NULL, m_audioInputId.c_str(), FALSE);
    if (SUCCEEDED(hr)) {
      hr = token->CreateInstance(NULL, CLSCTX_INPROC_SERVER, IID_ISpAudio,
                                 (void**)audio);
    }
    if (token) token->Release();
    if (SUCCEEDED(hr) && *audio) return hr;
    if (*audio) {
      (*audio)->Release();
      *audio = nullptr;
    }
    std::cout << "Chosen microphone not available, using the default. HRESULT: "
              << std::hex << hr << std::endl;
  }
  return CoCreateInstance(CLSID_SpMMAudioIn, NULL, CLSCTX_INPROC_SERVER,
                          IID_ISpAudio, (void**)audio);
}

// Crocuta: the microphones SAPI sees, with name and whether it's the system one.
void SpeechToTextWindowsPlugin::GetAudioInputs(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  flutter::EncodableList list;
  ISpObjectTokenCategory* category = nullptr;
  IEnumSpObjectTokens* tokens = nullptr;
  LPWSTR defaultId = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_SpObjectTokenCategory, NULL,
                                CLSCTX_INPROC_SERVER,
                                IID_ISpObjectTokenCategory, (void**)&category);
  if (SUCCEEDED(hr)) hr = category->SetId(SPCAT_AUDIOIN, FALSE);
  if (SUCCEEDED(hr)) category->GetDefaultTokenId(&defaultId);
  if (SUCCEEDED(hr)) hr = category->EnumTokens(NULL, NULL, &tokens);
  if (SUCCEEDED(hr) && tokens) {
    ISpObjectToken* token = nullptr;
    ULONG fetched = 0;
    while (tokens->Next(1, &token, &fetched) == S_OK && fetched == 1) {
      LPWSTR id = nullptr;
      LPWSTR name = nullptr;
      if (SUCCEEDED(token->GetId(&id)) &&
          SUCCEEDED(token->GetStringValue(NULL, &name))) {
        flutter::EncodableMap entry;
        entry[flutter::EncodableValue("id")] = flutter::EncodableValue(ToUtf8(id));
        entry[flutter::EncodableValue("name")] = flutter::EncodableValue(ToUtf8(name));
        entry[flutter::EncodableValue("default")] = flutter::EncodableValue(
            defaultId != nullptr && wcscmp(defaultId, id) == 0);
        list.push_back(flutter::EncodableValue(entry));
      }
      if (id) CoTaskMemFree(id);
      if (name) CoTaskMemFree(name);
      token->Release();
      token = nullptr;
    }
  }
  if (tokens) tokens->Release();
  if (category) category->Release();
  if (defaultId) CoTaskMemFree(defaultId);
  result->Success(flutter::EncodableValue(list));
}

// Crocuta: chooses the microphone. Takes effect right away if recognition is
// already ready and not listening; otherwise at the next initialize.
void SpeechToTextWindowsPlugin::SetAudioInput(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::lock_guard<std::mutex> lock(m_mutex);
  std::wstring id;
  if (const auto* args = std::get_if<flutter::EncodableMap>(method_call.arguments())) {
    auto it = args->find(flutter::EncodableValue("id"));
    if (it != args->end()) {
      if (const auto* text = std::get_if<std::string>(&it->second)) {
        id = FromUtf8(*text);
      }
    }
  }
  m_audioInputId = id;
  bool applied = false;
  if (m_initialized && !m_listening && m_cpRecognizer) {
    ISpAudio* audio = nullptr;
    HRESULT hr = CreateAudioInput(&audio);
    if (SUCCEEDED(hr)) {
      m_cpRecognizer->SetRecoState(SPRST_INACTIVE_WITH_PURGE);
      hr = m_cpRecognizer->SetInput(audio, TRUE);
      m_cpRecognizer->SetRecoState(SPRST_ACTIVE);
    }
    if (SUCCEEDED(hr)) {
      if (m_cpAudio) m_cpAudio->Release();
      m_cpAudio = audio;
      applied = true;
    } else if (audio) {
      audio->Release();
    }
  }
  result->Success(flutter::EncodableValue(applied || !m_initialized));
}

// Crocuta: starts recording from the chosen microphone (or the system
// one), mono at 16 kHz and 16 bit, Whisper's format: SAPI converts by
// itself. Replies when the microphone is open, or with the error.
void SpeechToTextWindowsPlugin::CaptureStart(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  EndCapture();
  {
    std::lock_guard<std::mutex> lock(m_captureMutex);
    m_captured.clear();
    m_captureError = S_OK;
  }
  std::wstring inputId;
  {
    std::lock_guard<std::mutex> lock(m_mutex);
    inputId = m_audioInputId;
  }
  auto opened = std::make_shared<std::promise<HRESULT>>();
  auto ready = opened->get_future();
  m_capturing = true;
  m_captureThread = std::thread([this, opened, inputId]() {
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ISpAudio* audio = nullptr;
    HRESULT hr = S_OK;
    {
      // CreateAudioInput reads the chosen microphone: the same as now.
      std::lock_guard<std::mutex> lock(m_mutex);
      std::wstring saved = m_audioInputId;
      m_audioInputId = inputId;
      hr = CreateAudioInput(&audio);
      m_audioInputId = saved;
    }
    WAVEFORMATEX format = {};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = 1;
    format.nSamplesPerSec = 16000;
    format.wBitsPerSample = 16;
    format.nBlockAlign = 2;
    format.nAvgBytesPerSec = 32000;
    if (SUCCEEDED(hr)) hr = audio->SetFormat(SPDFID_WaveFormatEx, &format);
    if (SUCCEEDED(hr)) hr = audio->SetState(SPAS_RUN, 0);
    opened->set_value(hr);
    // A tenth of a second at a time: it waits for EndCapture anyway, at most.
    BYTE buffer[3200];
    while (SUCCEEDED(hr) && m_capturing) {
      ULONG got = 0;
      hr = audio->Read(buffer, sizeof(buffer), &got);
      if (SUCCEEDED(hr) && got > 0) {
        std::lock_guard<std::mutex> lock(m_captureMutex);
        m_captured.insert(m_captured.end(), buffer, buffer + got);
      }
    }
    if (FAILED(hr)) {
      std::lock_guard<std::mutex> lock(m_captureMutex);
      m_captureError = hr;
    }
    if (audio) {
      audio->SetState(SPAS_CLOSED, 0);
      audio->Release();
    }
    CoUninitialize();
  });
  HRESULT hr = ready.wait_for(std::chrono::seconds(5)) == std::future_status::ready
                   ? ready.get()
                   : E_FAIL;
  if (FAILED(hr)) {
    EndCapture();
    char code[16];
    snprintf(code, sizeof(code), "%08lx", static_cast<unsigned long>(hr));
    result->Error("CAPTURE", std::string("Microphone not opened: ") + code);
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

// Crocuta: the audio that arrived since the last read (16-bit PCM bytes).
void SpeechToTextWindowsPlugin::CaptureRead(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::vector<uint8_t> out;
  HRESULT error = S_OK;
  {
    std::lock_guard<std::mutex> lock(m_captureMutex);
    out.swap(m_captured);
    error = m_captureError;
  }
  if (FAILED(error) && out.empty()) {
    char code[16];
    snprintf(code, sizeof(code), "%08lx", static_cast<unsigned long>(error));
    result->Error("CAPTURE", std::string("Microphone interrupted: ") + code);
    return;
  }
  result->Success(flutter::EncodableValue(out));
}

// Crocuta: stops recording and gives the last chunk.
void SpeechToTextWindowsPlugin::CaptureStop(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  EndCapture();
  std::vector<uint8_t> out;
  {
    std::lock_guard<std::mutex> lock(m_captureMutex);
    out.swap(m_captured);
  }
  result->Success(flutter::EncodableValue(out));
}

void SpeechToTextWindowsPlugin::EndCapture() {
  m_capturing = false;
  if (m_captureThread.joinable()) m_captureThread.join();
}

void SpeechToTextWindowsPlugin::SendTextRecognition(const std::string& text, bool is_final) {
  if (m_channel) {
    // Build JSON result with all required fields for compatibility
    std::string json_result = "{\"recognizedWords\":\"" + text +
                             "\",\"finalResult\":" + (is_final ? "true" : "false") +
                             ",\"alternates\":[{\"recognizedWords\":\"" + text +
                             "\",\"confidence\":0.85}],\"resultType\":" +
                             (is_final ? std::to_string(FINAL_RESULT) : std::to_string(PARTIAL_RESULT)) + "}";
    std::cout << "Sending to Flutter: " << json_result << std::endl;

    // Dispatch to UI thread using version-aware helper
    // Captures channel pointer and json_result by value for thread safety
    auto channel = m_channel.get();
    DispatchToUIThread([channel, json_result]() {
      channel->InvokeMethod("textRecognition",
          std::make_unique<flutter::EncodableValue>(json_result));
    });
  }
}

void SpeechToTextWindowsPlugin::SendError(const std::string& error) {
  if (m_channel) {
    std::cout << "Sending error: " << error << std::endl;
    
    // Dispatch to UI thread using version-aware helper
    auto channel = m_channel.get();
    DispatchToUIThread([channel, error]() {
      channel->InvokeMethod("notifyError",
          std::make_unique<flutter::EncodableValue>(error));
    });
  }
}

void SpeechToTextWindowsPlugin::SendStatus(const std::string& status) {
  if (m_channel) {
    std::cout << "Sending status: " << status << std::endl;
    
    // Dispatch to UI thread using version-aware helper
    auto channel = m_channel.get();
    DispatchToUIThread([channel, status]() {
      channel->InvokeMethod("notifyStatus",
          std::make_unique<flutter::EncodableValue>(status));
    });
  }
}

}  // namespace speech_to_text_windows

// C API export for Flutter plugin registration  
extern "C" __declspec(dllexport) void SpeechToTextWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  speech_to_text_windows::SpeechToTextWindowsPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}