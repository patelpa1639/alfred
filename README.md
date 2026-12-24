<p align="center">
  <img src="docs/icon.png" width="112" height="112" alt="Alfred icon" />
</p>

<h1 align="center">Alfred</h1>

<p align="center">
  <strong>Open-source, local-first, continuous-voice macOS desktop agent.</strong><br/>
  Skydive-style hands-free computer control — powered 100% by your own local models (NVIDIA DGX Spark, MLX, llama.cpp, vLLM, TensorFold, or Ollama).<br/>
  Zero cloud APIs required. Zero subscriptions.
</p>

<p align="center">
  <a href="https://fieldsignal.tech"><strong>FieldSignal</strong></a>
  &nbsp;·&nbsp; <a href="https://github.com/patelpa1639/alfred/releases/latest"><strong>Download macOS (Apple Silicon)</strong></a>
  &nbsp;·&nbsp; <a href="#what-makes-alfred-different">Features</a>
  &nbsp;·&nbsp; <a href="#quick-start">Quick Start</a>
  &nbsp;·&nbsp; <a href="#alfred-vl-4b-open-weights">Alfred-VL-4B Weights</a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="820" alt="Alfred live voice control demo on macOS" />
</p>

---

## What makes Alfred different

- **True Continuous Conversation Mode:** Say *"Hey Alfred"* (or *"Alfred"*) once and keep talking naturally for 5 minutes (resets every utterance; say *"go to sleep"* anytime). Interrupt and redirect mid-task without repeating the wake phrase.
- **Native 60fps Continuous Smooth Scroll:** Say *"scroll to the top and let's scroll together"*, then steer live with *"faster"*, *"slower"*, and *"stop"* — pixel-level `CGEvent` gliding with **zero LLM round trips**.
- **Conversational Local Fast-Path (<300 ms):** Strips natural speech fillers and mid-sentence pivots (*"hmm actually open YouTube Music"*, *"oh never mind go to X"*, *"pause this"*, *"switch screens to T3"*) so navigation, media keys, and fuzzy running-app switches execute locally in milliseconds without burning model tokens.
- **Smart Background Media Guard:** Short commands work hands-free even while YouTube or music plays through your speakers, while long background video narration is automatically ignored.
- **Engineered for Local Vision Models (DGX Spark / Apple Silicon):**
  - Explicit `reasoning_effort: "none"` + `enable_thinking: false` support for Qwen3 / Qwen4 local servers (no wasted hidden chain-of-thought latency).
  - `actions`-first streaming tool schema so the first click/action fires within ~200 ms of the first token.
  - Crisp single-frame 1024 px vision payloads + 100% KV-cached system/tool prefix.
  - 100% on-device speech stack: Earlybird-29M wake detection, Parakeet v2 CoreML STT, and Silero CoreML VAD.
- **Obsidian-Emerald FieldSignal UI:** Custom native Liquid Glass floating pill, animated emerald sonar mark, menu bar panel with `LOCAL` indicator, and custom app icon.

---

## Quick Start

### Option 1: Download Prebuilt App (macOS Apple Silicon)

1. Grab **`Alfred-v1.0.0-macos-arm64.zip`** from the [latest release](https://github.com/patelpa1639/alfred/releases/latest).
2. Unzip and move **`Alfred.app`** into `/Applications/`.
3. Open **Alfred** and grant **Microphone**, **Accessibility**, and **Screen Recording** in **System Settings → Privacy & Security**.
4. Point **Settings → Model & Keys → Local / Custom** at your OpenAI-compatible vision server (e.g. `http://127.0.0.1:18888/v1` for an SSH tunnel to a DGX Spark, or your local MLX / Ollama / llama.cpp endpoint).

> **Note:** Local community builds are ad-hoc / self-signed rather than Apple-notarized. If macOS Gatekeeper warns on first open, right-click `Alfred.app` → **Open** (or allow it in **System Settings → Privacy & Security**).

### Option 2: Build from Source (Recommended if modifying)

Requires macOS 14+ (Apple Silicon) and Xcode / Swift 6 toolchain.

```bash
git clone https://github.com/patelpa1639/alfred.git
cd alfred
./scripts/build_alfred.sh
cp -R build/Alfred.app /Applications/
open /Applications/Alfred.app
```

*(Tip: create a one-time local code-signing certificate named `"Alfred Local Dev"` in Keychain so macOS preserves Accessibility & Screen Recording permissions across rebuilds.)*

---

## Connecting to an NVIDIA DGX Spark (or Remote GPU Server)

Keep your local inference server bound to `127.0.0.1` on your Spark and forward it cleanly over SSH:

```bash
ssh -NT -L 127.0.0.1:18888:127.0.0.1:8888 user@your-dgx-spark
```

Then configure Alfred via Settings (or `defaults`):

```bash
defaults write com.fieldsignal.alfred jarvis.providerChoice -string "custom"
defaults write com.fieldsignal.alfred jarvis.custom.baseURL -string "http://127.0.0.1:18888/v1"
defaults write com.fieldsignal.alfred jarvis.custom.modelID -string "Qwen4-35B-FP8"
defaults write com.fieldsignal.alfred jarvis.reasoningEffort -string "lowest"
defaults write com.fieldsignal.alfred jarvis.wakeWord -string "alfred"
```

---

## Try These Voice Commands

- *"Hey Alfred, go to X — scroll to the top and let's scroll together"* → *"faster"* → *"slower"* → *"stop"*
- *"Actually open up YouTube Music"*
- *"Pause this"* / *"Play it"*
- *"Switch screens to Terminal"* (fuzzy-matches any running macOS app in <5 ms)
- *"Go to sleep"* (returns immediately to wake-word dormant mode)

---

## Alfred-VL-4B Open Weights

**`Alfred-VL-4B`** is our custom 4B vision-language model fine-tuned from `Qwen/Qwen3.5-4B` specifically for Alfred's macOS Accessibility Trees (`Screen2AX`), desktop vision grounding (`ShowUI`), and continuous-voice steering.

- **Apple Silicon MacBook (`2.8 GB` 4-bit MLX · `98 tok/s`):** [`patelpa1639/Alfred-VL-4B-MLX-4bit`](https://huggingface.co/patelpa1639/Alfred-VL-4B-MLX-4bit)
- **Full bf16 + LoRA Adapter (`8.5 GB` · DGX Spark / CUDA / vLLM):** [`patelpa1639/Alfred-VL-4B`](https://huggingface.co/patelpa1639/Alfred-VL-4B)

### Benchmarks

| Benchmark | Base `Qwen3.5-4B` | **Alfred-VL-4B** | Gain |
|---|---:|---:|---:|
| **Real macOS AX-Tree Accuracy** (`Screen2AX-Tree`, n=116) | 18.1% | **94.83%** | **+76.7 pts** |
| **Desktop + Web Vision Grounding** (`ScreenSpot`, n=120, unseen) | 0.0%* | **60.0%** | **+60.0 pts** |
| **Voice & Mid-Task Steering Accuracy** (Alfred Suite, n=150) | 4.0% | **100.0%** | **+96.0 pts** |

| Live Hardware Latency | **Alfred-VL-4B (4-bit MLX · M5 Pro)** | `Qwen4-35B-FP8` (DGX Spark) |
|---|---:|---:|
| **Voice & Steering** | **470 ms** (`81 ms` TTFT · `98 tok/s`) | 485 ms |
| **macOS AX-Tree Turn 1** | **561 ms** (`154 ms` TTFT · `98 tok/s`) | 473 ms |
| **Vision Screenshot Click** | **743 ms** (`322 ms` TTFT · `97 tok/s`) | 959 ms |
| **Footprint** | **2.8 GB** (`4.2 GB` peak RAM) | ~38 GB |

*\*Base `Qwen3.5-4B` fails Alfred's pixel-coordinate `execute_batch` JSON schema out of the box (valid JSON: 69.2% base → 97.5% Alfred-VL-4B).*

### Run Locally on Apple Silicon (No Spark / No Cloud)

```bash
uv venv --python 3.12 ~/.alfred-mlx
uv pip install --python ~/.alfred-mlx/bin/python "mlx-vlm>=0.8.0" "mlx>=0.24" fastapi uvicorn pillow huggingface_hub
~/.alfred-mlx/bin/hf download patelpa1639/Alfred-VL-4B-MLX-4bit --local-dir ~/.alfred-models/Alfred-VL-4B-4bit-mlx
~/.alfred-mlx/bin/python scripts/alfred_mlx_server.py
```

Point Alfred to `http://127.0.0.1:18890/v1` with Model ID `Alfred-VL-4B`.

---

## Credits & License

Built by [FieldSignal](https://fieldsignal.tech). Powered by local speech models (Earlybird, FluidAudio / Parakeet v2, Silero VAD).

Released under the **MIT License** — see [LICENSE](LICENSE).
