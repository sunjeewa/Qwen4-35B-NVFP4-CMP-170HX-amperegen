# Qwen4-35B-A3B NVFP4 + DFlash2 on CMP 170HX / A100 (64-80 GB)

> **12K tok/s prefill, 349 tok/s avg decode (519 tok/s peak), 512K context, vision + built-in /dashboard**
>
> Powered by [**amperegen**](https://github.com/sunjeewa/amperegen) `v0.5.3` (bare-metal C++20 + CUDA single binary). Built by [@sunjeewa](https://github.com/sunjeewa).

A self-contained, zero-dependency serving kit for [`RadixArk/Qwen4-35B-A3B-NVFP4`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-NVFP4) + [`RadixArk/Qwen4-35B-A3B-Dflash2`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2).

No CUDA Toolkit, no Python venv, no PyTorch, no Node.js, and no compiler required. The launcher downloads the prebuilt CUDA-bundled `amperegen` binary and resumes Hugging Face weight downloads automatically, starts an OpenAI-compatible HTTP/SSE server, and opens the built-in live telemetry dashboard at `/dashboard`.

---

## Requirements

| | |
|---|---|
| **Target GPU** | NVIDIA CMP 170HX / A100 (64-80 GB HBM2e, sm_80) |
| **VRAM** | >= 64 GB (On 64 GB GPUs: `--ple-offload cpu --dense-fp8 on --kv-pool-gb 12` supports 512K context. On 80 GB GPUs (unlocked CMP 170HX / A100 80GB), you can switch to `--ple-offload gpu` to hold 100% of weights in HBM2e.) |
| **System RAM** | >= 32 GB |
| **Disk** | ~50 GB free |
| **Driver** | Latest NVIDIA Driver (580+ on Windows / 570+ on Linux; CUDA + MSVC runtime bundled) |
| **Speculative decoding** | DFlash2 (b=8) |
| **Vision** | 27-layer native ViT (--vision on) |

Everything stays inside this folder (`runtime/` and `models/`). Nothing is installed system-wide unless you opt into `linux/install-systemd.sh`.

---

## Quick Start (Windows)

1. Clone this repo or click **Code -> Download ZIP** and extract it.
2. Double-click **`windows\START-HERE.bat`**.
   - Downloads the prebuilt `amperegen v0.5.3` Windows full ZIP (cuBLAS + cuBLASLt bundled).
   - Downloads the model + drafter safetensors from Hugging Face with automatic resume (closing the window or rebooting picks up where it left off).
   - Starts the OpenAI API server on `http://127.0.0.1:8000/v1` and opens **`http://127.0.0.1:8000/dashboard`** in your browser.
3. Every day after that, double-click **`windows\start.bat`** (starts immediately with no downloads). Stop with `Ctrl+C` or **`windows\stop.bat`**.

*(Optional: set `HF_TOKEN` in your environment for faster Hugging Face downloads.)*

---

## Quick Start (Linux)

```bash
git clone https://github.com/sunjeewa/Qwen4-35B-NVFP4-CMP-170HX-amperegen.git
cd Qwen4-35B-NVFP4-CMP-170HX-amperegen
./linux/start.sh
```

- Daily restart (skip download checks): `./linux/start.sh --no-download`
- Run in background: `./linux/start.sh --bg` (stop with `./linux/stop.sh`)
- Install as a systemd service: `./linux/install-systemd.sh`
- Live telemetry dashboard: `http://127.0.0.1:8000/dashboard`

---

## Test the OpenAI API

```bash
curl http://127.0.0.1:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen4-35B-A3B-NVFP4",
    "messages": [{"role": "user", "content": "Explain paged KV caching in 3 bullet points."}],
    "stream": true
  }'
```

Point any OpenAI-compatible client (Open WebUI, Cline, Roo Code, Continue, OpenCode, Cherry Studio) to `http://127.0.0.1:8000/v1` with model `Qwen4-35B-A3B-NVFP4`.

---

## Verified Benchmarks

Measured with `bench_standard.py --preset standard --fixed-prompts --temperature 0.0` (thinking: `default`, raw receipt in [`benchmarks/bench_standard.json`](benchmarks/bench_standard.json)).

### Context-Depth Sweep (Cold Prefill + Decode)

| Case | Prompt Toks | TTFT (ms) | Prefill (tok/s) | Decode (tok/s) | Mean tau |
|---|---:|---:|---:|---:|---:|
| `pp512_tg128` | 476 | 65.0 | **7,327.7** | **494.15** | 5.25 |
| `pp4K_tg128` | 4,148 | 344.7 | **12,034.2** | **327.08** | 3.70 |
| `pp8K_tg128` | 8,164 | 683.3 | **11,947.5** | **278.24** | 3.10 |
| `pp16K_tg128` | 16,404 | 1,520.7 | **10,787.4** | **246.89** | 2.72 |
| `pp32K_tg128` | 32,916 | 3,294.3 | **9,991.9** | **318.35** | 3.62 |

### Domain Mix (tg=256, greedy)

| Domain | Prompt | TTFT (ms) | Decode (tok/s) | TPOT (ms) | Mean tau |
|---|---:|---:|---:|---:|---:|
| `code` | 92 | 148.3 | **298.28** | 3.35 | 3.01 |
| `math` | 142 | 36.8 | **518.55** | 1.93 | 5.29 |
| `json` | 124 | 35.5 | **291.29** | 3.43 | 2.95 |
| `reasoning` | 107 | 33.9 | **284.12** | 3.52 | 2.93 |
| `prose` | 100 | 33.2 | **230.54** | 4.34 | 2.32 |
| `rag_qa_4k` | 4,152 | 344.4 | **470.45** | 2.13 | 5.35 |
| **Mean / Geomean** | - | 105.3 | **348.87** / 334.00 | - | **3.64** |

### Concurrency Sweep (ISL~1024, OSL=256)

| Concurrency | OK | TTFT p50 / p95 (ms) | User TG p50 (tok/s) | Agg Output (tok/s) |
|---:|---:|---:|---:|---:|
| `C=1` | 1/1 | 103.7 / 103.7 | 527.12 | **413.69** |
| `C=2` | 2/2 | 157.4 / 204.8 | 257.75 | **429.61** |
| `C=4` | 4/4 | 306.1 / 606.4 | 168.06 | **534.23** |
| `C=8` | 8/8 | 789.4 / 1,812.4 | 125.84 | **541.25** |

### Hybrid Prefix Cache (8K Shared Multi-Turn)

| Turn | Prompt Toks | TTFT (ms) | Effective PP (tok/s) | Decode (tok/s) | Speedup |
|---|---:|---:|---:|---:|---:|
| Cold Turn 1 | 8,373 | 775.7 | 10,794.4 | 413.86 | 1.00x |
| Warm Turn 2 | 8,975 | **98.8** | **90,834.6** | 252.96 | **7.85x** |

---

## Exact Launch Configuration (`kit.json`)

```bash
amperegen \
  --model-path ./models/Qwen4-35B-A3B-NVFP4 \
  --draft-path ./models/Qwen4-35B-A3B-Dflash2 \
  --served-model-name Qwen4-35B-A3B-NVFP4 \
  --host 0.0.0.0 \
  --port 8000 \
  --ple-offload cpu \
  --dense-fp8 on \
  --vision on \
  --kv-pool-gb 12 \
  --prefix-cache-slots 16 \
  --chunked-prefill-size 8192 \
  --context-length 524288 \
  --max-running-requests 16 \
  --block-size 8
```

### Notes

- Benchmarked on CMP 170HX 64 GB (`sm_80`, 210W) with 512K context and CUDA graphs enabled.
- On 80 GB cards (unlocked CMP 170HX 80 GB or A100 80 GB), change `--ple-offload cpu` to `--ple-offload gpu` to keep the entire 44.3 GB model resident in HBM2e.

---

## Engine & Credits

- Inference engine: [**sunjeewa/amperegen**](https://github.com/sunjeewa/amperegen) (Apache-2.0)
- Target weights: [`RadixArk/Qwen4-35B-A3B-NVFP4`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-NVFP4)
- Drafter weights: [`RadixArk/Qwen4-35B-A3B-Dflash2`](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2)
