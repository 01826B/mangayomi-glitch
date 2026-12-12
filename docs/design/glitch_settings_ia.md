# Glitch settings: one home per feature

## Problem

Upscale and translation settings were spread over unrelated screens, and
the same row appeared in several of them with different scopes:

| Setting | Where it showed up before |
| --- | --- |
| Manga upscale mode | Glitch › Upscale › Manga (global), reader panel (per series), extension sheet (per extension) |
| Remote upscale model, result format, concurrent upscales | Glitch Assistant screen › Upscale |
| Server upscale concurrency, server max pixels | Glitch Assistant › Remote settings |
| Upscale ahead, max pixels, labels, queue, cache (global) | Glitch › Upscale › Manga **and** reader panel |
| Translator, languages, OCR, summary (global) | Glitch › Translation |
| Same rows as per-series overrides + AI API / Model links | reader panel, series menu › Translation settings, novel settings |
| Translate ahead (global) | Glitch › Translation **and** reader panel |
| AI API (device-side OpenAI-compatible endpoint) | Glitch top level, linked from Translation |
| Assistant translation models, OpenAI/Claude keys, instructions, stored translations, OCR server | Glitch Assistant › Remote settings |

A user who wants to change "how upscale works" has to know whether the knob
belongs to the device, the series, or the Assistant server.

## Principles

1. **One home per feature.** Glitch › Upscale and Glitch › Translation are
   the only places global settings for the feature are edited, including
   the Glitch Assistant server's settings for that feature.
2. **Scope ladder, stated once.** Series override › extension default ›
   global. In-context surfaces (reader panel, series sheet, extension
   sheet, novel settings) show only their own scope's rows plus one link
   row to the feature's home. A global row never appears in an in-context
   panel.
3. **Glitch Assistant is a connection, not a feature.** Its screen holds
   the connection (address, token, check) and server operations (version,
   update, logs, network, WireGuard, cast relay, delegated downloads,
   tool install). Feature knobs it used to hold move to the feature home.
4. **Apple HIG settings conventions, inside the Shiori design system.**
   Group rows by task, with a short group title; say consequences and
   scope in a group footer, not in row titles; show the current value as
   trailing text; disclose engine-specific rows only where they apply;
   one label per concept everywhere; no row is repeated on a page. Use only
   Shiori components (`ShioriSettingsGroup`, `ShioriSettingRow`,
   `ShioriSwitchRow`, `showShioriChoice`, `showShioriSheet`); no new
   visual styles.

## Target structure

```
Glitch
├─ Features
│  ├─ Upscale ›          (section 'upscale')
│  │   ├─ Manga ›        (section 'upscale-manga')  UpscaleMangaSettingsGlitch
│  │   │   └─ Model downloads › (route '/glitchModels')  upscale models only
│  │   └─ Anime ›        (section 'upscale-anime')  unchanged
│  └─ Translation ›      (section 'translate')      TranslateSettingsGlitch, with the text recognition model
│      └─ AI API ›       (route '/glitchAiApi')     settings search only; the page shows the chosen service inline
├─ Connections
│  ├─ Glitch Assistant › (route '/glitchAssistant')
│  │   └─ Server management › (was "Remote settings")
│  └─ Live Sync ›
└─ App: Reader, Player, Novel, Browse, Navigation, Library, Downloads,
        Network, Chromecast, Reset per-series Glitch settings
```

### Glitch › Upscale › Manga (`UpscaleMangaSettingsGlitch`)

Two questions, asked once: where pages are upscaled (처리 장치 / Run on:
Off, This device, Glitch Assistant) and with which model. The model list
holds only what the chosen processor can run, and the group after the first
shows only that processor's options, so this device's settings and the
Assistant's never sit side by side. "Glitch Assistant" names a processor
only; it is no longer a model, and "Same as reader" is gone.

| Group | Rows |
| --- | --- |
| *(none)* | 처리 장치 / Run on, 모델 / Model (hidden when Off), 글리치 어시스턴트 연결 link (Assistant chosen, no address), 업스케일 최대 픽셀 (both processors) — footer: model scope ladder; the processor is the same for every series |
| 이 기기 / This device *(This device, or Off when the Assistant wasn't the last processor)* | Neural Engine · NPU tile, NPU 준비 (devices with an NPU), 모델 다운로드 link |
| 글리치 어시스턴트 / Glitch Assistant *(Assistant only)* | 결과 형식, 이 기기의 동시 요청 수, 서버 설정 › (`AssistantServerSettingsLinkGlitch(upscale)`: 서버 동시 처리 수, 서버 최대 픽셀) |
| 미리 처리 / Ahead of reading | 미리 업스케일할 수량, 다운로드 업스케일 |
| 표시 / Display | 업스케일 문구 표시, 다운로드 업스케일 문구 표시, 업스케일 대기 표시 |
| 저장공간 / Storage | 업스케일 캐시 삭제 |

### Models belong to their feature, and the selected one is always named

A feature's page lists only that feature's models; there is no page with
both upscale and recognition models.

- Glitch: the Upscale and Translation rows say what is set now, such as
  "Manga · This device · waifu2x" and "OpenAI · gpt-5" (`GlitchSectionGlitch.summary`).
  The Assistant's translation model is on its server, so that row names only
  the Assistant.
- Model downloads: the model this device upscales with is in its own
  "현재 선택된 모델 / Selected model" group; the rest are "다른 모델 / Other models".
- Translation › Manga: the recognition model's row says "사용 중 / In use" while
  text recognition uses it.
- Series sheets: the model row says "기본값 · X / Default · X", and the translator
  row names the AI service's model under it.

### Glitch › Translation (`TranslateSettingsGlitch`)

| Group | Rows |
| --- | --- |
| 번역 엔진 / Translator | 번역 수단, 번역 일관성 요약, 글리치 어시스턴트 연결 link (Assistant used, no address) |
| *(OpenAI, Claude, OpenAI compatible)* | `AiApiSettingsGlitch(provider:)`: that service only — 서버 주소 (compatible), API 키, 모델, 출력 한도, 만화/소설 지침; saved on this device |
| *(Glitch Assistant)* | `AssistantServerSettingsGlitch(translate)` |
| 언어 / Languages | 원문 언어, 번역 언어 |
| 만화 / Manga | 글자 인식, 기기 글자 인식 모델 (`OcrModelRowGlitch`), NPU·GPU 준비 (Android; device recognition needs it), OCR compute units, 디코딩 compute units, 시작할 때 모델 불러오기, 호환번역 요청 |
| *(text recognition is the Assistant)* | `AssistantServerSettingsGlitch(recognition)` |
| 미리 처리 / Ahead of reading | 미리 번역할 수량, 다운로드 미리 번역 |
| 저장공간 / Storage | 번역 캐시 관리, 소설 번역 캐시 |

Footer on the page: translation is turned on per series from the reader
panel or series menu › Translation settings.

### Assistant server groups (`AssistantServerSettingsGlitch`)

Rendered on the feature page; nothing when no Assistant address is set; one
explanatory row with retry when it is set but unreachable.

| Feature | Group title | Rows (titles kept from Remote settings) |
| --- | --- | --- |
| upscale (own page: Upscale › 서버 설정) | 어시스턴트 서버 / Assistant server | 서버 동시 처리 수 / Server concurrency, 서버 최대 픽셀(0=제한 없음) / Server maximum pixels (0 = no limit) |
| translate | 어시스턴트 서버 / Assistant server | 번역 모델 rows, 로컬 API rows, 번역 모델 미리 적재, 서버 AI API › |
| translate | 번역 지침 / Translation instructions | 만화/소설 지침 |
| translate | 어시스턴트 번역 저장소 / Assistant stored translations | 저장된 번역 list |
| recognition | 어시스턴트 글자 인식 / Assistant OCR | 글자 인식 동시 처리 수, 글자 인식 미리 적재 |
| translateApi (own page: 서버 AI API) | 서버 AI API / Server AI API | OpenAI/Claude 키·모델 the server uses |

Every server group's footer says it is saved on the Assistant server, for
every device that uses it.

### Upscale model resolution

The model comes from the scope ladder (series › extension › global) and
the processor from the global setting. On the Assistant, the requested
model is the one the server runs (`RemoteUpscaleConfigGlitch.modelFor`), so
a series' model always applies. The server model stored in the config is
used only for the legacy global "Glitch Assistant" value and for models only
this device can run. Storage is unchanged: the processor is
`RemoteUpscaleConfigGlitch.enabled`, the global model is the stored global
mode, and a stored "Glitch Assistant" value reads as the server model.

### In-context surfaces

| Surface | Shows |
| --- | --- |
| Manga reader panel | Upscale: 이 작품의 모델 / Model for this series (Follow default, Off, or a model the global processor runs; shows "Default · <model>" while following) + link "업스케일 설정" › upscale-manga. Translation: per-series translation rows + summary of this chapter + link "번역 설정" › translate. Display & input unchanged. |
| Series menu › Translation settings, novel settings | Per-series translation rows + link "번역 설정". |
| Extension sheet | Extension default upscale: Off or a model the global processor runs, + footer stating the scope ladder. |
| Glitch Assistant screen | 연결 / Connection: 서버 주소, 서버 토큰, 연결 확인. 서버 관리 / Server management ›. 사용하는 기능 / Used by: links to Upscale, Translation, Downloads, Chromecast (the only list of feature links; Server management has none). |

Per-series translation rows: the switch, translator, OCR, languages,
compatible requests, summary. The global-only rows (AI API link, Model
settings link) are removed from per-series surfaces. While a series'
values differ from the global ones, "Reset to settings for every series"
copies the global values and keeps the series' on/off switch (the override
stores the switch, so dropping it would turn translation off).

## Code

| Symbol | File |
| --- | --- |
| `GlitchSettingsLinkRowGlitch(title:, section:/route:)` | `lib/glitch/modules/more/settings/settings_link_glitch.dart` |
| `UpscaleMangaSettingsGlitch` | `lib/glitch/modules/more/settings/upscale_settings_glitch.dart` |
| `MangaUpscaleTileGlitch` (global Run on and Model rows; series model row) | `lib/glitch/modules/manga/reader/upscale_glitch.dart` |
| `UpscaleProcessorGlitch`, `upscaleProcessorGlitch`, `upscaleModelChoicesProviderGlitch` | `lib/glitch/services/upscale/upscale_glitch.dart` |
| `TranslateSettingsGlitch` | `lib/glitch/modules/more/settings/translate_settings_glitch.dart` |
| `AiApiSettingsGlitch(provider:)` | `lib/glitch/modules/more/settings/ai_api_screen_glitch.dart` |
| `AssistantServerSettingsGlitch(feature)`, `AssistantServerFeatureGlitch`, `AssistantServerSettingsLinkGlitch` | `lib/glitch/modules/more/settings/assistant_server_settings_glitch.dart` |

## Settings search index entries for moved rows

`settings_index_glitch.dart` rows (ko, en, target):

- 처리 장치 / Run on, 업스케일 모델 / 결과 형식 / 이 기기의 동시 요청 수 → `upscale-manga`
- 원격 설정 → renamed 서버 관리 / Server management, `/glitchAssistant`
- 업스케일 서버 설정 / Upscale server settings → `upscale-manga`
- 어시스턴트 번역 모델 / Assistant translation models → `translate`
- 서버 AI API / Server AI API → `translate`
- 어시스턴트 글자 인식 / Assistant OCR → `translate`
- 어시스턴트 번역 지침 / Assistant translation instructions → `translate`
- 어시스턴트 저장 번역 / Assistant stored translations → `translate`
- `/glitchAiApi` rows: section label 글리치 › 번역 › AI API / Glitch › Translation › AI API

## Out of scope

- Storage: the Assistant address/token stay inside `RemoteUpscaleConfigGlitch`;
  no settings migration, no backup/live-sync key changes.
- Anime pages, beyond replacing a duplicated global row in the player panel
  with a link.
- New Riverpod code generation.
