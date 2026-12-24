# Third-Party Licenses

Every dependency, model, and dataset used by zclack, with the license verified directly from
its source. Rendered in the app's Acknowledgements view.

| Component | Version | Source | License | Ships in app? | Verified |
|---|---|---|---|---|---|
| FluidAudio | 0.18.7 (rev a4a2679) | https://github.com/FluidInference/FluidAudio | Apache-2.0 | Yes (ADR-008) | 2026-12-23 |
| fastcluster (via FluidAudio FastClusterWrapper) | bundled in FluidAudio 0.18.7 | https://github.com/fastcluster/fastcluster | BSD-2-Clause | Yes (ADR-008) | 2026-12-23 |
| MachTaskSelfWrapper (FluidAudio target) | bundled in FluidAudio 0.18.7 | https://github.com/FluidInference/FluidAudio | Apache-2.0 (FluidAudio's own code, no separate license) | Yes (ADR-008) | 2026-12-23 |
| NemoTextProcessing xcframework (text-processing-rs), plus its statically linked NVIDIA NeMo Text Processing grammars (Apache-2.0) and rustfst (MIT OR Apache-2.0) | v0.3.4 (FluidAudio's ThirdPartyLicenses file says v0.3.0) | https://github.com/FluidInference/text-processing-rs | Apache-2.0 | No. Downloaded at build time, not linked (`traits: []`) | 2026-11-29 |
| WhisperKit (argmax-oss-swift) | 1.1.1 (rev 1bbc57c) | https://github.com/argmaxinc/argmax-oss-swift | MIT | No (spike only; not linked into the app) | 2026-11-29 |
| swift-transformers-derived sources (Hub, Tokenizers in argmax-oss-swift `ArgmaxCore`, linked via WhisperKit) | as vendored in argmax-oss-swift 1.1.1 | https://github.com/huggingface/swift-transformers | Apache-2.0 (per argmax-oss-swift NOTICES) | No (spike only; not linked into the app) | 2026-11-29 |
| swift-argument-parser | 1.8.2 (rev 6a52f32) | https://github.com/apple/swift-argument-parser | Apache-2.0 | No (used only by argmax-oss-swift `ArgmaxCLI` target; not a dependency of the `WhisperKit` target we link) | 2026-11-29 |
| Parakeet TDT 0.6B v3 weights (CoreML conversion by FluidInference) | HF main @ 7dd20fe6b1797d35f5e3307e8b1732d9a178edfe (`FluidInference/parakeet-tdt-0.6b-v3-coreml`); upstream `nvidia/parakeet-tdt-0.6b-v3` @ 541d1f99c6b0c3cd0b11a95167540bb8edefd82b | https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3 | CC-BY-4.0 (ADR-005) | Yes: bundled in Contents/Resources/Models (ADR-004, ADR-009) | 2026-11-29 |
| Silero VAD weights (CoreML conversion by FluidInference) | HF main @ b419383c55c110e2c9271fa6ee0ea83d03c70d96 (`FluidInference/silero-vad-coreml`) | https://github.com/snakers4/silero-vad | MIT | Yes: bundled in Contents/Resources/Models (ADR-004, ADR-009) | 2026-11-29 |
| Whisper weights (CoreML conversion by Argmax) | HF main @ 0f63a7800b00dd0226abd051b906c246e1907482 (`argmaxinc/whisperkit-coreml`) | https://github.com/openai/whisper | MIT | No (spike only; not linked into the app) | 2026-11-29 |
| Apple FoundationModels (Apple system framework) | macOS 26+ SDK (Xcode 27.2 or later) | Apple macOS SDK | Apple system framework | Yes (on-device `SystemLanguageModel` only, never Private Cloud Compute; ADR-010) | 2026-11-30 |
| LibriSpeech test-clean (50 utterances) | openslr 12 | https://www.openslr.org/12 | CC-BY-4.0 | No (dev test data, not committed) | 2026-11-29 |

### Verification notes

- **Importable models (ADR-016):** `Tools/models/models.json` (shipped in the app with `models.sha256`) lists the models a user may import in Settings: Parakeet TDT 0.6B v3 (CC-BY-4.0, ADR-005) and Silero VAD (MIT), the same two models as above, with the same files. Import adds no model or license. Adding a model to that list needs a row in this register (`check-licenses.sh` fails without one) and the owner's approval.

- **Apple FoundationModels:** use is governed by the Apple Developer Program License Agreement (3.3.11(A)) and Apple's Foundation Models Framework Acceptable Use Requirements, reviewed 2026-12-01 in `docs/legal/foundation-models-terms.md`. zclack only rewrites the user's own dictation on-device. No attribution notice is required by those texts; Apple model output is never used to train another model.
- **Code licenses** were read from the resolved checkouts in `Packages/ZclackEngines/.build/checkouts/`: FluidAudio `LICENSE` (Apache-2.0), argmax-oss-swift `LICENSE` ("MIT License", Copyright 2024 argmax, inc.), swift-argument-parser `LICENSE.txt` (Apache-2.0), FluidAudio `ThirdPartyLicenses/fastcluster-LICENSE.md` (BSD 2-Clause; Copyright Daniel Muellner until 1.1.23, Google Inc. from 1.1.24).
- **FluidAudio 0.18.7** (2026-12-23): `LICENSE` and every file in `ThirdPartyLicenses` are unchanged since 0.18.5, and so are the sources of FastClusterWrapper and MachTaskSelfWrapper. The release adds no dependency or binary target; NemoTextProcessing stays at v0.3.4.
- **FluidAudio compile options:** used with `traits: []`. This disables the `NemoTextProcessing`, `TTS` and `Diarizer` traits. The `LuxTtsG2pResources` target (data derived from espeak-ng GPL-3.0-or-later, FrequencyWords CC-BY-SA-4.0; see FluidAudio `ThirdPartyLicenses/LuxTtsEnglishG2P-LICENSE.md`) is a dependency only under the `TTS` trait. It is not built and no G2P resource files exist in `.build`. Do not enable the `TTS` trait without a new ADR. Other FluidAudio ThirdPartyLicenses files (VBx, Japanese G2P, Kokoro G2P) cover diarizer/TTS code, also trait-gated off.
- **NemoTextProcessing:** SwiftPM downloads the prebuilt xcframework at resolve time even with traits disabled. Verified not compiled or linked (verbose build log has zero references, test binary has no NemoTextProcessing symbols). License read from FluidAudio `ThirdPartyLicenses/NemoTextProcessing-LICENSE.md`: "License: Apache License, Version 2.0" (its embedded components: NVIDIA NeMo Text Processing Apache-2.0, rustfst "MIT OR Apache-2.0"). The upstream repo's `LICENSE` at tag v0.3.4 is Apache-2.0.
- **FastClusterWrapper / MachTaskSelfWrapper:** FastClusterWrapper's README and `fastcluster_internal.hpp` header state the BSD 2-Clause fastcluster license. MachTaskSelfWrapper has no license header and is FluidAudio's own code under its Apache-2.0 `LICENSE`.
- **WhisperKit dependencies:** the `WhisperKit` target depends only on `ArgmaxCore`. swift-argument-parser is a dependency of the `ArgmaxCLI` executable target only, so it is not linked into `WhisperKitEngine`. `ArgmaxCore` contains files derived from swift-transformers (Apache-2.0, Copyright 2022 Hugging Face SAS), listed in argmax-oss-swift `NOTICES`. If shipped, the Apache-2.0 text and this attribution must be included.
- **Model cards** (read via `https://huggingface.co/<repo>/raw/main/README.md`):
  - `nvidia/parakeet-tdt-0.6b-v3`: front matter `license: cc-by-4.0`; text "GOVERNING TERMS: Use of this model is governed by the CC-BY-4.0 license". Approved in ADR-005.
  - `FluidInference/parakeet-tdt-0.6b-v3-coreml`: **conflicting**. Front matter tag says `cc-by-4.0`; the card text says "Apache 2.0. See the FluidAudio repository for details". Treated as a conversion of the NVIDIA weights, so the upstream NVIDIA CC-BY-4.0 governs (ADR-005).
  - `FluidInference/silero-vad-coreml`: front matter `license: mit`; text "License: MIT". Upstream snakers4/silero-vad `LICENSE`: "MIT License, Copyright (c) 2020-present Silero Team".
  - `argmaxinc/whisperkit-coreml`: front matter `license: mit`; no additional terms in the card. Upstream openai/whisper `LICENSE`: "MIT License, Copyright (c) 2022 OpenAI".
  - LibriSpeech (https://www.openslr.org/12): "License: CC BY 4.0". Used as dev test data only, not committed or shipped.

### Developer tools (not shipped)

| Tool | Version | Source | License | Verified |
|---|---|---|---|---|
| XcodeGen | 2.49.0 | https://github.com/yonaskolb/XcodeGen | MIT | 2026-11-29 |
| Task | 3.53.1 | https://github.com/go-task/task | MIT | 2026-12-22 |

### Attribution

Parakeet TDT 0.6B v3 by NVIDIA, licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).
Converted to CoreML by FluidInference. zclack does not modify the weights.
