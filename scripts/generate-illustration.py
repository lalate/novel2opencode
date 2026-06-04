#!/usr/bin/env python3
"""
novel2hermes — SD 1.5 挿絵生成スクリプト

Usage:
    python3 scripts/generate-illustration.py               # 対話モード
    python3 scripts/generate-illustration.py --scene "..."  # 直接指定
    python3 scripts/generate-illustration.py --list-scenes  # 定義済みシーン一覧
    python3 scripts/generate-illustration.py --scene ch1_xor --seed 42  # 特定シーン

初回実行時にモデルを ~/.cache/huggingface/ にダウンロードします（約1.4GB）。
"""

import argparse
import os
import sys
import json
import time
import platform
from pathlib import Path

# ── 依存遅延import（初回実行時にdiffusersがなければエラー表示）──
_HAS_DEPS = True
try:
    import torch
    import diffusers
    from diffusers import StableDiffusionPipeline
    from PIL import Image
except ImportError as e:
    _HAS_DEPS = False
    _IMP_ERR = str(e)


# ── パス ──
REPO_ROOT = Path(__file__).resolve().parent.parent
OUTPUT_DIR = REPO_ROOT / "illustrations"
os.makedirs(OUTPUT_DIR, exist_ok=True)


# ── 定義済みシーン ──
# 各シーン: { "prompt": ..., "negative": ..., "width": ..., "height": ..., "guidance_scale": ..., "num_inference_steps": ... }
# negative, width, height は省略可（デフォルト値使用）

PREDEFINED_SCENES = {
    "ch1_xor": {
        "title": "第1章 — XOR発見の瞬間",
        "description": "深夜のオフィス、モニタに浮かぶネオングリーンの発光線",
        "prompt": (
            "dark office at night, IT security analyst in his mid-30s sitting at desk, "
            "two computer monitors on desk, left monitor showing green-on-black data readout, "
            "right monitor showing pure black screen with a single thin neon-green horizontal line, "
            "blue-white monitor light illuminating face from below, "
            "coffee cup on desk with steam, dark atmosphere, cinematic lighting, "
            "photorealistic, highly detailed, 8K, moody atmosphere, "
            "corporate office environment, late night atmosphere, technical setting"
        ),
        "negative": (
            "anime, manga, cartoon, illustration, painting, drawing, "
            "low quality, blurry, distorted, deformed, bad anatomy, "
            "extra fingers, missing fingers, text overlay, watermark, signature, "
            "bright daylight, cheerful, smiling, fantasy, magic"
        ),
        "width": 512,
        "height": 512,
        "guidance_scale": 7.5,
        "num_inference_steps": 25,
        "seed": None,  # random
    },
    "ch1_xor_closeup": {
        "title": "第1章 — 4096%拡大",
        "description": "物理グリッドを重ねた拡大画面、1μmの隙間",
        "prompt": (
            "extreme close-up of computer monitor screen, pixel grid overlay visible, "
            "teal and dark blue pixel pattern, one single pixel glowing bright neon green, "
            "screen door effect, OLED pixel structure visible, "
            "technical macro photography, digital display macro shot, "
            "dark environment, monitor glow, photorealistic, highly detailed"
        ),
        "negative": (
            "anime, cartoon, illustration, painting, drawing, text overlay, "
            "watermark, signature, credits, blurry, distorted, low quality"
        ),
        "width": 512,
        "height": 512,
        "guidance_scale": 7.0,
        "num_inference_steps": 20,
        "seed": None,
    },
    "ch2_desk_analysis": {
        "title": "第2章 — 三層構造の解析",
        "description": "PdfPig解析結果が並ぶモニタ、コーヒーとメモ書き",
        "prompt": (
            "IT forensics analyst working late, desk with technical documents scattered, "
            "monitor showing hex dump and PDF structure analysis code, "
            "coffee mug, sticky notes with technical handwriting, "
            "blue light from monitor, dark office background, "
            "cinematic mood, photorealistic, highly detailed, atmospheric lighting"
        ),
        "negative": (
            "anime, cartoon, illustration, painting, drawing, "
            "low quality, blurry, distorted, text overlay, watermark"
        ),
        "width": 512,
        "height": 512,
        "guidance_scale": 7.5,
        "num_inference_steps": 25,
        "seed": None,
    },
    "ch4_datacenter": {
        "title": "第4章 — データセンター潜入",
        "description": "サーバーラックの隙間、薄暗いデータセンター",
        "prompt": (
            "inside a data center at night, rows of server racks with blinking LED lights, "
            "blue and green status lights, dark corridor between server rows, "
            "a laptop hidden behind server rack, slight glow from screen, "
            "industrial atmosphere, cold blue lighting, "
            "photorealistic, highly detailed, cinematic, atmospheric, "
            "surveillance camera perspective, wide angle"
        ),
        "negative": (
            "anime, cartoon, illustration, painting, drawing, "
            "people, person, human, bright daylight, low quality, blurry"
        ),
        "width": 512,
        "height": 512,
        "guidance_scale": 7.5,
        "num_inference_steps": 25,
        "seed": None,
    },
}


# ── ヘルパー ──

def list_scenes():
    """定義済みシーン一覧を表示"""
    print("定義済みシーン:")
    print(f"  {'ID':<20} {'タイトル':<30} {'説明'}")
    print(f"  {'─'*20} {'─'*30} {'─'*30}")
    for sid, scene in PREDEFINED_SCENES.items():
        print(f"  {sid:<20} {scene['title']:<30} {scene['description']}")


def check_device():
    """利用可能なデバイスを判定"""
    if torch.cuda.is_available():
        device = "cuda"
        gpu_name = torch.cuda.get_device_name(0)
        vram_gb = torch.cuda.get_device_properties(0).total_memory / 1e9
        print(f"🖥️  GPU: {gpu_name} ({vram_gb:.1f} GB VRAM)")
        # メモリ制約チェック
        if vram_gb < 4:
            print("⚠️  VRAMが少ないため、--low-memory モード推奨")
        return device
    elif hasattr(torch, "mps") and torch.backends.mps.is_available():
        print("🖥️  Using MPS (Apple Silicon)")
        return "mps"
    else:
        print("🖥️  Using CPU (遅いです)")
        return "cpu"


def load_pipeline(device, low_memory=False):
    """パイプラインのロード"""
    model_id = "runwayml/stable-diffusion-v1-5"
    print(f"📦 Loading model: {model_id} ...")
    
    t0 = time.time()
    
    pipe = StableDiffusionPipeline.from_pretrained(
        model_id,
        torch_dtype=torch.float32,  # Pascal (CC 6.1) は fp16 非対応
        safety_checker=None,         # NSFWフィルタ無効化（小説挿絵用）
        requires_safety_checker=False,
    )
    
    if low_memory:
        pipe.enable_attention_slicing()
        print("🔪 Attention slicing enabled (low memory mode)")
    
    pipe = pipe.to(device)
    print(f"⏱️  Load time: {time.time() - t0:.1f}s")
    
    return pipe


def generate(pipe, device, scene, params):
    """画像生成"""
    prompt = params.get("prompt", scene)
    negative = params.get("negative", "")
    width = params.get("width", 512)
    height = params.get("height", 512)
    guidance_scale = params.get("guidance_scale", 7.5)
    num_inference_steps = params.get("num_inference_steps", 25)
    seed = params.get("seed")
    
    generator = None
    if seed is not None:
        generator = torch.Generator(device=device).manual_seed(seed)
        seed_str = str(seed)
    else:
        seed = torch.seed()
        generator = torch.Generator(device=device).manual_seed(seed)
        seed_str = str(seed)
    
    print(f"\n🎨 Generating...")
    print(f"   Prompt: {prompt[:80]}...")
    print(f"   Size: {width}x{height}")
    print(f"   Steps: {num_inference_steps}, CFG: {guidance_scale}")
    print(f"   Seed: {seed_str}")
    
    t0 = time.time()
    
    with torch.no_grad():
        result = pipe(
            prompt=prompt,
            negative_prompt=negative,
            width=width,
            height=height,
            guidance_scale=guidance_scale,
            num_inference_steps=num_inference_steps,
            generator=generator,
        )
    
    image = result.images[0]
    elapsed = time.time() - t0
    print(f"⏱️  Generation time: {elapsed:.1f}s")
    
    # 保存
    timestamp = time.strftime("%Y%m%d-%H%M%S")
    filename = f"illust_{timestamp}_seed{seed}.png"
    filepath = OUTPUT_DIR / filename
    image.save(filepath)
    print(f"💾 Saved: {filepath}")
    
    # VRAM使用量表示
    if device == "cuda":
        allocated = torch.cuda.memory_allocated() / 1e6
        reserved = torch.cuda.memory_reserved() / 1e6
        print(f"   VRAM: {allocated:.0f}MB allocated, {reserved:.0f}MB reserved")
    
    return image, filepath


# ── メイン ──

def main():
    parser = argparse.ArgumentParser(description="novel2hermes 挿絵生成")
    parser.add_argument("--scene", "-s", type=str, default=None,
                        help=f"シーンID ({', '.join(PREDEFINED_SCENES.keys())})")
    parser.add_argument("--list-scenes", action="store_true",
                        help="定義済みシーン一覧")
    parser.add_argument("--prompt", "-p", type=str, default=None,
                        help="カスタムプロンプト")
    parser.add_argument("--negative", type=str, default=None,
                        help="ネガティブプロンプト")
    parser.add_argument("--seed", type=int, default=None,
                        help="乱数シード")
    parser.add_argument("--steps", type=int, default=25,
                        help="推論ステップ数 (default: 25)")
    parser.add_argument("--guidance", type=float, default=7.5,
                        help="CFGスケール (default: 7.5)")
    parser.add_argument("--width", type=int, default=512,
                        help="画像幅 (default: 512)")
    parser.add_argument("--height", type=int, default=512,
                        help="画像高さ (default: 512)")
    parser.add_argument("--low-memory", action="store_true",
                        help="低メモリモード（attention slicing有効）")
    parser.add_argument("--model", type=str, default="runwayml/stable-diffusion-v1-5",
                        help="モデルID (default: runwayml/stable-diffusion-v1-5)")
    
    args = parser.parse_args()
    
    # 依存関係チェック
    if not _HAS_DEPS:
        print(f"❌ 依存パッケージ不足: {_IMP_ERR}")
        print("   source ~/vecmemori/.venv/bin/activate  # 有効化してから再実行")
        sys.exit(1)
    
    # シーン一覧表示
    if args.list_scenes:
        list_scenes()
        sys.exit(0)
    
    # シーンまたはプロンプトの解決
    params = {}
    title = "カスタム生成"
    
    if args.scene:
        if args.scene not in PREDEFINED_SCENES:
            print(f"❌ 不明なシーン: '{args.scene}'")
            print(f"   利用可能: {', '.join(PREDEFINED_SCENES.keys())}")
            sys.exit(1)
        scene_data = PREDEFINED_SCENES[args.scene]
        params = dict(scene_data)
        title = scene_data["title"]
        print(f"\n{'='*60}")
        print(f"📖 {title}")
        print(f"   {scene_data['description']}")
        print(f"{'='*60}")
    else:
        if not args.prompt:
            print("❌ --scene または --prompt のいずれかを指定してください")
            print("   利用可能なシーン一覧: --list-scenes")
            sys.exit(1)
        params = {
            "prompt": args.prompt,
            "negative": args.negative or "",
            "width": args.width,
            "height": args.height,
            "guidance_scale": args.guidance,
            "num_inference_steps": args.steps,
            "seed": args.seed,
        }
    
    # コマンドライン引数でオーバーライド
    if args.prompt:
        params["prompt"] = args.prompt
    if args.negative is not None:
        params["negative"] = args.negative
    if args.seed is not None:
        params["seed"] = args.seed
    if args.steps != 25:
        params["num_inference_steps"] = args.steps
    if args.guidance != 7.5:
        params["guidance_scale"] = args.guidance
    if args.width != 512:
        params["width"] = args.width
    if args.height != 512:
        params["height"] = args.height
    
    # デバイス確認
    device = check_device()
    
    # モデルロード
    if args.model != "runwayml/stable-diffusion-v1-5":
        print(f"📦 Using custom model: {args.model}")
    
    pipe = load_pipeline(device, low_memory=args.low_memory)
    
    # 生成
    image, filepath = generate(pipe, device, args.scene or args.prompt, params)
    
    print(f"\n✅ 完了: {filepath}")
    print(f"   seed: {params.get('seed', 'random')}")


if __name__ == "__main__":
    main()
