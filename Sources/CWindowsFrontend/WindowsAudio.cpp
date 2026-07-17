#include "WindowsAudio.h"

#ifdef _WIN32

#define NOMINMAX
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfmediaengine.h>
#include <oleauto.h>
#include <shlwapi.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <new>
#include <string>
#include <utility>
#include <vector>

#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "shlwapi.lib")

namespace {

constexpr float kDefaultVolume = 0.36f;

enum AudioEvent : unsigned int {
    AudioEventNone = 0,
    AudioEventEnded = 1 << 0,
    AudioEventError = 1 << 1,
    AudioEventPlaying = 1 << 2
};

class MediaEngineCallback final : public IMFMediaEngineNotify {
public:
    MediaEngineCallback() : referenceCount(1), pendingEvents(AudioEventNone) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID interfaceID, void **object) override {
        if (object == nullptr) {
            return E_POINTER;
        }
        *object = nullptr;
        if (IsEqualIID(interfaceID, IID_IUnknown) ||
            IsEqualIID(interfaceID, __uuidof(IMFMediaEngineNotify))) {
            *object = static_cast<IMFMediaEngineNotify *>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }

    ULONG STDMETHODCALLTYPE AddRef() override {
        return referenceCount.fetch_add(1) + 1;
    }

    ULONG STDMETHODCALLTYPE Release() override {
        const ULONG remaining = referenceCount.fetch_sub(1) - 1;
        if (remaining == 0) {
            delete this;
        }
        return remaining;
    }

    HRESULT STDMETHODCALLTYPE EventNotify(
        DWORD event,
        DWORD_PTR,
        DWORD
    ) override {
        switch (event) {
        case MF_MEDIA_ENGINE_EVENT_ENDED:
            pendingEvents.fetch_or(AudioEventEnded);
            break;
        case MF_MEDIA_ENGINE_EVENT_ERROR:
        case MF_MEDIA_ENGINE_EVENT_STREAMRENDERINGERROR:
            pendingEvents.fetch_or(AudioEventError);
            break;
        case MF_MEDIA_ENGINE_EVENT_PLAYING:
            pendingEvents.fetch_or(AudioEventPlaying);
            break;
        default:
            break;
        }
        return S_OK;
    }

    unsigned int consumeEvents() {
        return pendingEvents.exchange(AudioEventNone);
    }

    void clearEvents() {
        pendingEvents.store(AudioEventNone);
    }

private:
    std::atomic<ULONG> referenceCount;
    std::atomic<unsigned int> pendingEvents;
};

std::wstring joinPath(const std::wstring &directory, const std::wstring &component) {
    if (directory.empty()) {
        return component;
    }
    const wchar_t last = directory.back();
    if (last == L'\\' || last == L'/') {
        return directory + component;
    }
    return directory + L"\\" + component;
}

std::wstring parentPath(std::wstring path) {
    while (path.size() > 3 && (path.back() == L'\\' || path.back() == L'/')) {
        path.pop_back();
    }
    const std::wstring::size_type separator = path.find_last_of(L"\\/");
    if (separator == std::wstring::npos) {
        return std::wstring();
    }
    if (separator == 2 && path.size() >= 2 && path[1] == L':') {
        return path.substr(0, 3);
    }
    return path.substr(0, separator);
}

std::wstring executableDirectory() {
    std::vector<wchar_t> path(32768);
    const DWORD length = GetModuleFileNameW(
        nullptr,
        path.data(),
        static_cast<DWORD>(path.size())
    );
    if (length == 0 || length >= path.size()) {
        return std::wstring();
    }
    return parentPath(std::wstring(path.data(), length));
}

std::wstring currentDirectory() {
    const DWORD requiredLength = GetCurrentDirectoryW(0, nullptr);
    if (requiredLength == 0) {
        return std::wstring();
    }
    std::vector<wchar_t> path(requiredLength);
    const DWORD length = GetCurrentDirectoryW(requiredLength, path.data());
    if (length == 0 || length >= requiredLength) {
        return std::wstring();
    }
    return std::wstring(path.data(), length);
}

void addCandidate(std::vector<std::wstring> &candidates, const std::wstring &path) {
    if (!path.empty() && std::find(candidates.begin(), candidates.end(), path) == candidates.end()) {
        candidates.push_back(path);
    }
}

std::vector<std::wstring> musicDirectories() {
    std::vector<std::wstring> candidates;
    const std::wstring executable = executableDirectory();
    if (!executable.empty()) {
        addCandidate(candidates, joinPath(executable, L"Assets\\External\\Music"));
        addCandidate(candidates, joinPath(executable, L"Music"));
    }

    const std::wstring working = currentDirectory();
    if (!working.empty()) {
        addCandidate(
            candidates,
            joinPath(working, L"Sources\\MiniRTS\\Assets\\External\\Music")
        );
    }

    std::wstring ancestor = executable;
    for (int depth = 0; depth < 8 && !ancestor.empty(); ++depth) {
        addCandidate(
            candidates,
            joinPath(ancestor, L"Sources\\MiniRTS\\Assets\\External\\Music")
        );
        const std::wstring parent = parentPath(ancestor);
        if (parent.empty() || parent == ancestor) {
            break;
        }
        ancestor = parent;
    }
    return candidates;
}

std::vector<std::wstring> oggFiles(const std::wstring &directory) {
    std::vector<std::wstring> files;
    WIN32_FIND_DATAW data = {};
    const std::wstring pattern = joinPath(directory, L"*.ogg");
    HANDLE search = FindFirstFileW(pattern.c_str(), &data);
    if (search == INVALID_HANDLE_VALUE) {
        return files;
    }
    do {
        if ((data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
            files.push_back(joinPath(directory, data.cFileName));
        }
    } while (FindNextFileW(search, &data) != 0);
    FindClose(search);
    std::sort(files.begin(), files.end(), [](const std::wstring &left, const std::wstring &right) {
        return CompareStringOrdinal(left.c_str(), -1, right.c_str(), -1, TRUE) == CSTR_LESS_THAN;
    });
    return files;
}

std::vector<std::wstring> discoverPlaylist() {
    for (const std::wstring &directory : musicDirectories()) {
        std::vector<std::wstring> files = oggFiles(directory);
        if (!files.empty()) {
            return files;
        }
    }
    return std::vector<std::wstring>();
}

std::wstring fileURL(const std::wstring &path) {
    std::vector<wchar_t> url(32768);
    DWORD length = static_cast<DWORD>(url.size());
    if (FAILED(UrlCreateFromPathW(path.c_str(), url.data(), &length, 0))) {
        return std::wstring();
    }
    return std::wstring(url.data());
}

} // namespace

struct MRTSWindowsAudio {
    std::vector<std::wstring> playlist;
    size_t trackIndex = 0;
    size_t consecutiveFailures = 0;
    IMFMediaEngine *engine = nullptr;
    MediaEngineCallback *callback = nullptr;
    bool mediaFoundationStarted = false;
    bool comInitialized = false;
    bool disabled = false;
    float volume = kDefaultVolume;
};

namespace {

bool loadCurrentTrack(MRTSWindowsAudio *audio) {
    if (audio == nullptr || audio->engine == nullptr || audio->callback == nullptr ||
        audio->trackIndex >= audio->playlist.size()) {
        return false;
    }
    const std::wstring url = fileURL(audio->playlist[audio->trackIndex]);
    if (url.empty()) {
        return false;
    }
    BSTR source = SysAllocString(url.c_str());
    if (source == nullptr) {
        return false;
    }
    audio->callback->clearEvents();
    const HRESULT sourceResult = audio->engine->SetSource(source);
    SysFreeString(source);
    if (FAILED(sourceResult)) {
        return false;
    }
    return SUCCEEDED(audio->engine->Load());
}

bool loadFromTrack(MRTSWindowsAudio *audio, size_t firstTrack) {
    if (audio == nullptr || audio->playlist.empty()) {
        return false;
    }
    for (size_t attempt = 0; attempt < audio->playlist.size(); ++attempt) {
        audio->trackIndex = (firstTrack + attempt) % audio->playlist.size();
        if (loadCurrentTrack(audio)) {
            return true;
        }
        ++audio->consecutiveFailures;
        if (audio->consecutiveFailures >= audio->playlist.size()) {
            break;
        }
    }
    audio->disabled = true;
    return false;
}

void shutDownAudio(MRTSWindowsAudio *audio) {
    if (audio == nullptr) {
        return;
    }
    if (audio->engine != nullptr) {
        audio->engine->Pause();
        audio->engine->Shutdown();
        audio->engine->Release();
        audio->engine = nullptr;
    }
    if (audio->callback != nullptr) {
        audio->callback->Release();
        audio->callback = nullptr;
    }
    if (audio->mediaFoundationStarted) {
        MFShutdown();
        audio->mediaFoundationStarted = false;
    }
    if (audio->comInitialized) {
        CoUninitialize();
        audio->comInitialized = false;
    }
}

} // namespace

extern "C" MRTSWindowsAudio *mrts_windows_audio_create(void) {
    std::vector<std::wstring> playlist = discoverPlaylist();
    if (playlist.empty()) {
        return nullptr;
    }

    MRTSWindowsAudio *audio = new (std::nothrow) MRTSWindowsAudio();
    if (audio == nullptr) {
        return nullptr;
    }
    audio->playlist = std::move(playlist);

    const HRESULT comResult = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (SUCCEEDED(comResult)) {
        audio->comInitialized = true;
    } else if (comResult != RPC_E_CHANGED_MODE) {
        delete audio;
        return nullptr;
    }

    if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_FULL))) {
        shutDownAudio(audio);
        delete audio;
        return nullptr;
    }
    audio->mediaFoundationStarted = true;

    audio->callback = new (std::nothrow) MediaEngineCallback();
    IMFAttributes *attributes = nullptr;
    IMFMediaEngineClassFactory *factory = nullptr;
    HRESULT result = audio->callback == nullptr ? E_OUTOFMEMORY : S_OK;
    if (SUCCEEDED(result)) {
        result = MFCreateAttributes(&attributes, 1);
    }
    if (SUCCEEDED(result)) {
        result = attributes->SetUnknown(MF_MEDIA_ENGINE_CALLBACK, audio->callback);
    }
    if (SUCCEEDED(result)) {
        result = CoCreateInstance(
            CLSID_MFMediaEngineClassFactory,
            nullptr,
            CLSCTX_INPROC_SERVER,
            __uuidof(IMFMediaEngineClassFactory),
            reinterpret_cast<void **>(&factory)
        );
    }
    if (SUCCEEDED(result)) {
        result = factory->CreateInstance(
            MF_MEDIA_ENGINE_AUDIOONLY,
            attributes,
            &audio->engine
        );
    }
    if (factory != nullptr) {
        factory->Release();
    }
    if (attributes != nullptr) {
        attributes->Release();
    }
    if (FAILED(result)) {
        shutDownAudio(audio);
        delete audio;
        return nullptr;
    }

    audio->engine->SetAutoPlay(TRUE);
    audio->engine->SetLoop(FALSE);
    audio->engine->SetMuted(FALSE);
    audio->engine->SetVolume(static_cast<double>(audio->volume));
    if (!loadFromTrack(audio, 0)) {
        shutDownAudio(audio);
        delete audio;
        return nullptr;
    }
    return audio;
}

extern "C" void mrts_windows_audio_update(MRTSWindowsAudio *audio) {
    if (audio == nullptr || audio->disabled || audio->callback == nullptr) {
        return;
    }
    const unsigned int events = audio->callback->consumeEvents();
    if ((events & AudioEventPlaying) != 0) {
        audio->consecutiveFailures = 0;
    }
    if ((events & AudioEventError) != 0) {
        ++audio->consecutiveFailures;
        if (audio->consecutiveFailures >= audio->playlist.size()) {
            audio->disabled = true;
            return;
        }
        loadFromTrack(audio, audio->trackIndex + 1);
    } else if ((events & AudioEventEnded) != 0) {
        audio->consecutiveFailures = 0;
        loadFromTrack(audio, audio->trackIndex + 1);
    }
}

extern "C" void mrts_windows_audio_set_volume(MRTSWindowsAudio *audio, float volume) {
    if (audio == nullptr || !std::isfinite(volume)) {
        return;
    }
    audio->volume = std::max(0.0f, std::min(1.0f, volume));
    if (audio->engine != nullptr) {
        audio->engine->SetVolume(static_cast<double>(audio->volume));
    }
}

extern "C" float mrts_windows_audio_get_volume(const MRTSWindowsAudio *audio) {
    return audio != nullptr ? audio->volume : kDefaultVolume;
}

extern "C" void mrts_windows_audio_destroy(MRTSWindowsAudio *audio) {
    if (audio == nullptr) {
        return;
    }
    shutDownAudio(audio);
    delete audio;
}

#else

struct MRTSWindowsAudio {};

extern "C" MRTSWindowsAudio *mrts_windows_audio_create(void) {
    return nullptr;
}

extern "C" void mrts_windows_audio_update(MRTSWindowsAudio *) {}

extern "C" void mrts_windows_audio_set_volume(MRTSWindowsAudio *, float) {}

extern "C" float mrts_windows_audio_get_volume(const MRTSWindowsAudio *) {
    return 0.36f;
}

extern "C" void mrts_windows_audio_destroy(MRTSWindowsAudio *) {}

#endif
