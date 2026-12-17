#!/usr/bin/env python3
"""NetProbe Android 图标生成器。

输入 design/icon-light.png（1024 全幅 RGB，由 tools/make_icon.py 渲染），
输出 Flutter 工程 android/app/src/main/res 下所需的全部图标资源：

  mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png           传统图标（48~192）
  mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher_round.png     圆形裁切图标
  mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher_foreground.png  自适应图标前景（108dp 画布）
  mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher_background.png  自适应图标背景（108dp 画布）
  mipmap-anydpi-v26/ic_launcher.xml / ic_launcher_round.xml

自适应图标说明：
  Android 8+ 的图标画布是 108dp，只有中央 72dp 保证可见（圆形遮罩直径 72dp），
  安全区为中央 66dp。源图里的玻璃圆盘直径约占画面 62%，直接铺满会被裁掉边缘，
  所以前景内容缩到 0.90 倍再放进 108dp 画布（圆盘直径约 60dp，落在安全区内），
  并用大半径羽化圆把前景裁成 88dp 的圆；背景取同一张图按 1/0.90 放大，
  使前景边缘与背景像素连续，桌面做视差位移时也不会露缝。

用法：
    python3 tools/make_android_icons.py            # 输出到 flutter/android/.../res
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "design" / "icon-light.png"
RES = ROOT / "flutter" / "android" / "app" / "src" / "main" / "res"

# Android 密度档位：目录名 → 1dp 对应像素数
DENSITIES = {
    "mdpi": 1.0,
    "hdpi": 1.5,
    "xhdpi": 2.0,
    "xxhdpi": 3.0,
    "xxxhdpi": 4.0,
}

LEGACY_SIZE_DP = 48      # 传统 mipmap 图标 48dp
ADAPTIVE_SIZE_DP = 108   # 自适应图标画布 108dp
CONTENT_SCALE = 0.90     # 前景内容缩放（让圆盘落进 66dp 安全区）
FG_ALPHA_IN_DP = 39.0    # 前景完全不透明的半径
FG_ALPHA_OUT_DP = 45.0   # 前景完全透明的半径（>36dp 可见区，<54dp 画布半宽）


def render_legacy(src: Image.Image, px: int, round_icon: bool) -> Image.Image:
    """传统图标：全幅铺满；圆角由启动器决定，圆形版自己裁圆。"""
    img = src.resize((px, px), Image.LANCZOS)
    if not round_icon:
        return img
    scale = 4  # 超采样做抗锯齿圆形遮罩
    big = src.resize((px * scale, px * scale), Image.LANCZOS)
    mask = Image.new("L", (px * scale, px * scale), 0)
    d = ImageDraw.Draw(mask)
    pad = int(px * scale * 0.02)
    d.ellipse((pad, pad, px * scale - pad, px * scale - pad), fill=255)
    mask = mask.resize((px, px), Image.LANCZOS)
    out = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    out.paste(big.resize((px, px), Image.LANCZOS), (0, 0), mask)
    return out


def render_adaptive(src: Image.Image, px: int) -> tuple[Image.Image, Image.Image]:
    """自适应图标：前景为羽化圆内的内容，背景为放大 1/CONTENT_SCALE 的同图。"""
    canvas = ADAPTIVE_SIZE_DP  # 以 dp 为单位做几何计算

    # 背景：放大 1/CONTENT_SCALE，使背景在任意点的像素都等于前景内容在该点的像素
    bg_scale = 1.0 / CONTENT_SCALE
    bg_px = int(round(px * bg_scale))
    bg_big = src.resize((bg_px, bg_px), Image.LANCZOS)
    off = (bg_px - px) // 2
    background = bg_big.crop((off, off, off + px, off + px)).convert("RGBA")

    # 前景：同样的放大图，再按 dp 半径羽化裁成圆形
    content_px = int(round(px * CONTENT_SCALE))
    fg_img = src.resize((content_px, content_px), Image.LANCZOS)
    layer = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    off = (px - content_px) // 2
    layer.paste(fg_img, (off, off))

    ss = 2
    big = px * ss
    k = big / canvas  # dp → 超采样像素
    r_in, r_out = FG_ALPHA_IN_DP * k, FG_ALPHA_OUT_DP * k
    c = (big - 1) / 2.0
    yy, xx = np.mgrid[0:big, 0:big].astype(np.float32)
    dist = np.hypot(xx - c, yy - c)
    t = np.clip((r_out - dist) / (r_out - r_in), 0.0, 1.0)
    alpha = (t * t * (3.0 - 2.0 * t) * 255.0).astype(np.uint8)
    mask = Image.fromarray(alpha, mode="L").resize((px, px), Image.LANCZOS)
    layer.putalpha(mask)
    return layer, background


def main() -> int:
    if not SRC.exists():
        print(f"missing source icon: {SRC}", file=sys.stderr)
        return 1
    src = Image.open(SRC).convert("RGB")
    if src.size != (1024, 1024):
        print(f"unexpected source size {src.size}, expected 1024x1024", file=sys.stderr)
        return 1

    written = []
    for name, factor in DENSITIES.items():
        folder = RES / f"mipmap-{name}"
        folder.mkdir(parents=True, exist_ok=True)

        legacy_px = int(round(LEGACY_SIZE_DP * factor))
        render_legacy(src, legacy_px, round_icon=False).save(folder / "ic_launcher.png", optimize=True)
        render_legacy(src, legacy_px, round_icon=True).save(folder / "ic_launcher_round.png", optimize=True)

        adaptive_px = int(round(ADAPTIVE_SIZE_DP * factor))
        fg, bg = render_adaptive(src, adaptive_px)
        fg.save(folder / "ic_launcher_foreground.png", optimize=True)
        bg.convert("RGB").save(folder / "ic_launcher_background.png", optimize=True)

        written += [
            folder / "ic_launcher.png",
            folder / "ic_launcher_round.png",
            folder / "ic_launcher_foreground.png",
            folder / "ic_launcher_background.png",
        ]

    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    adaptive_xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""
    for fname in ("ic_launcher.xml", "ic_launcher_round.xml"):
        (anydpi / fname).write_text(adaptive_xml, encoding="utf-8")
        written.append(anydpi / fname)

    for p in written:
        rel = p.relative_to(ROOT)
        extra = ""
        if p.suffix == ".png":
            with Image.open(p) as im:
                extra = f"  {im.size[0]}x{im.size[1]} {im.mode}"
        print(f"wrote {rel}{extra}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
