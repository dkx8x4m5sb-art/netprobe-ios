#!/usr/bin/env python3
"""NetProbe iOS 图标生成器（Light / Dark）。

纯 numpy 程序化渲染，不依赖外部素材：
  · 背景：品牌蓝渐变 + 柔和顶光 + 暗角
  · 主体：一块有厚度的平板玻璃（边缘圆角倒角 → 法线 → 折射 / 色散）
  · 材质：菲涅尔反射 + 环境天光 + 边缘 AO + 细亮边
  · 图案：速度表弧、刻度、指针、轴心（与 App 内 DialBackdrop 同一视觉语言）
  · 图案本体为半透明「白玻璃」浮雕，带倒角受光与柔和投影

两套主题共用同一套几何与渲染管线，仅切换颜色 / 吸收 / 反射 / 光照参数。

用法：
    python3 tools/make_icon.py [输出目录]        # 默认输出到 design/
"""

from __future__ import annotations

import math
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

SIZE = 1024
SS = int(os.environ.get("ICON_SS", "2"))  # 超采样倍数
N = SIZE * SS
CENTER = SIZE / 2.0

# ---------------------------------------------------------------- 几何参数 --
R_DISK = 316.0        # 玻璃切片半径
BEVEL_W = 26.0        # 边缘倒角宽度（像素）
THICK = 27.0          # 倒角凸起高度 → 决定边缘折射强度
ARC_R = 248.0         # 速度表弧半径
ARC_W = 16.0          # 速度表弧线宽
ARC_A0 = 135.0        # 起点（左下）
ARC_A1 = 45.0         # 终点（右下），顺时针经顶部 270°
TICK_R0 = 205.0       # 刻度内端
TICK_R1 = 225.0       # 刻度外端
TICK_W = 6.6
TICK_N = 16
NEEDLE_ANGLE = -52.0  # 指针方向（右上）
NEEDLE_LEN = 210.0
NEEDLE_R0 = 23.0
NEEDLE_R1 = 10.0
HUB_R = 42.0          # 轴心半径

# 主光方向（指向光源，屏幕坐标 y 向下）
LX, LY, LZ = -0.50, -0.66, 0.56
_ln = math.sqrt(LX * LX + LY * LY + LZ * LZ)
LX, LY, LZ = LX / _ln, LY / _ln, LZ / _ln
L2X, L2Y = -0.55, -0.75
_l2 = math.hypot(L2X, L2Y)
L2X, L2Y = L2X / _l2, L2Y / _l2


# ------------------------------------------------------------------ 工具 --
def hexcol(h: str) -> np.ndarray:
    h = h.lstrip("#")
    return np.array([int(h[i : i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)


def srgb_to_lin(c):
    c = np.asarray(c, dtype=np.float32)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4).astype(np.float32)


def lin_to_srgb(c: np.ndarray) -> np.ndarray:
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055).astype(np.float32)


def smoothstep(e0: float, e1: float, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def bilinear(img: np.ndarray, x: np.ndarray, y: np.ndarray) -> np.ndarray:
    """在超采样像素坐标系内做双线性采样。x/y 为 1024 画布坐标（相对中心）。"""
    H, W = img.shape[:2]
    xs = np.clip((x + CENTER) * SS - 0.5, 0.0, W - 1.001)
    ys = np.clip((y + CENTER) * SS - 0.5, 0.0, H - 1.001)
    x0 = np.floor(xs).astype(np.int32)
    y0 = np.floor(ys).astype(np.int32)
    fx = (xs - x0)[..., None].astype(np.float32)
    fy = (ys - y0)[..., None].astype(np.float32)
    a = img[y0, x0]
    b = img[y0, x0 + 1]
    c = img[y0 + 1, x0]
    d = img[y0 + 1, x0 + 1]
    top = a + (b - a) * fx
    bot = c + (d - c) * fx
    return top + (bot - top) * fy


# ------------------------------------------------------------------ 主题 --
THEMES = {
    "light": dict(
        bg=("#2AA4FF", "#0A50DA", "#04178A"),
        gain_light=(0.55, 0.80, 1.05),
        gain_bounce=(0.20, 0.42, 0.75),
        gain_inner=(0.03, 0.05, 0.08),
        bg_glow=0.25,
        bg_spot=0.085,
        bg_band=0.030,
        bg_vignette=0.16,
        shadow=0.26,
        shadow_near=0.20,
        shadow_dy=24.0,
        shadow_sigma=40.0,
        absorb=(0.10, 0.040, 0.0),
        frost=(0.86, 0.94, 1.0),
        frost_mix=0.007,
        glass_gain=1.02,
        env_sky=(0.82, 0.93, 1.0),
        env_sky_w=0.68,
        spec_w=0.95,
        fresnel_min=0.028,
        fresnel_pow=4.6,
        top_sheen=0.004,
        crescent=0.055,
        surface_sheen=0.020,
        rebound=0.007,
        rim_w=0.30,
        rim2_w=1.00,
        ao_w=0.22,
        thickness_shade=0.24,
        glyph=(0.975, 0.988, 1.0),
        glyph_op=0.86,
        glyph_shadow=0.10,
        tick_op=0.78,
        arc_op=0.99,
        arc_hi=0.10,
    ),
    "dark": dict(
        bg=("#0A2F70", "#020E28", "#000104"),
        gain_light=(0.45, 0.78, 1.15),
        gain_bounce=(0.12, 0.30, 0.65),
        gain_inner=(0.005, 0.025, 0.07),
        bg_glow=0.28,
        bg_spot=0.065,
        bg_band=0.018,
        bg_vignette=0.30,
        shadow=0.34,
        shadow_near=0.24,
        shadow_dy=22.0,
        shadow_sigma=34.0,
        absorb=(0.08, 0.040, 0.010),
        frost=(0.22, 0.40, 0.85),
        frost_mix=0.003,
        glass_gain=1.00,
        env_sky=(0.36, 0.56, 1.0),
        env_sky_w=0.60,
        spec_w=0.90,
        fresnel_min=0.05,
        fresnel_pow=4.0,
        top_sheen=0.002,
        crescent=0.020,
        surface_sheen=0.008,
        rebound=0.006,
        rim_w=0.34,
        rim2_w=1.15,
        ao_w=0.30,
        thickness_shade=0.34,
        glyph=(0.955, 0.975, 1.0),
        glyph_op=0.86,
        glyph_shadow=0.20,
        tick_op=0.74,
        arc_op=0.98,
        arc_hi=0.12,
    ),
}


# ------------------------------------------------------------------ 背景 --
def make_background(u, v, th):
    c0 = srgb_to_lin(hexcol(th["bg"][0]))
    c1 = srgb_to_lin(hexcol(th["bg"][1]))
    c2 = srgb_to_lin(hexcol(th["bg"][2]))

    # 对角线渐变：左上亮 → 右下深
    t = np.clip(((u + v) / (2.0 * CENTER)) * 0.5 + 0.5, 0.0, 1.0)
    t = t * t * (3.0 - 2.0 * t)
    w0 = 1.0 - smoothstep(0.0, 0.58, t)
    w2 = smoothstep(0.32, 1.0, t)
    w1 = 1.0 - w0 - w2
    bg = (
        c0[None, None, :] * w0[..., None]
        + c1[None, None, :] * w1[..., None]
        + c2[None, None, :] * w2[..., None]
    )

    # 以下光效全部用「乘法增益」：提亮但不去饱和，避免背景被白光洗成灰蓝
    # 左上柔光（模拟环境顶光，跨过玻璃边缘使折射可见）
    glow = np.exp(-(((u + 90.0) ** 2 + (v + 130.0) ** 2) / (2.0 * 310.0 ** 2))).astype(np.float32)
    bg = bg * (1.0 + glow[..., None] * np.array(th["gain_light"], dtype=np.float32) * th["bg_glow"])

    # 右下极弱反弹光
    bounce = np.exp(-(((u - 210.0) ** 2 + (v - 300.0) ** 2) / (2.0 * 330.0 ** 2))).astype(np.float32)
    bg = bg * (1.0 + bounce[..., None] * np.array(th["gain_bounce"], dtype=np.float32))

    # 中央偏左上的柔和光池：为玻璃折射提供可见的参照
    spot = np.exp(-(((u + 70.0) ** 2 + (v + 50.0) ** 2) / (2.0 * 250.0 ** 2))).astype(np.float32)
    bg = bg * (1.0 + spot[..., None] * np.array(th["gain_light"], dtype=np.float32) * th["bg_spot"] * 3.0)

    # 斜向宽光带（极柔和）
    band_t = np.clip((u * 0.55 + v * 0.83) / 700.0 + 0.5, 0.0, 1.0)
    band = np.exp(-(((band_t - 0.30) / 0.16) ** 2)).astype(np.float32)
    bg = bg * (1.0 + band[..., None] * np.array(th["gain_light"], dtype=np.float32) * th["bg_band"] * 3.0)

    # 暗角
    rc = np.sqrt(u * u + v * v) / 720.0
    vig = 1.0 - th["bg_vignette"] * smoothstep(0.55, 1.05, rc)
    bg = bg * vig[..., None]
    return bg.astype(np.float32)


# -------------------------------------------------------------- 形状 SDF --
def sdf_circle(u, v, cx, cy, r):
    return np.hypot(u - cx, v - cy) - r


def sdf_ring(u, v, r0, width):
    return np.abs(np.hypot(u, v) - r0) - width * 0.5


def sdf_arc(u, v, r0, width, a0, a1):
    """顺时针（屏幕 y 向下）从 a0 到 a1 的圆弧，圆角端点。"""
    rr = np.hypot(u, v)
    ang = np.degrees(np.arctan2(v, u)) % 360.0
    span = (a1 - a0) % 360.0
    rel = (ang - a0) % 360.0
    in_arc = rel <= span
    d_ring = np.abs(rr - r0) - width * 0.5
    p0x, p0y = r0 * math.cos(math.radians(a0)), r0 * math.sin(math.radians(a0))
    p1x, p1y = r0 * math.cos(math.radians(a1)), r0 * math.sin(math.radians(a1))
    d_cap = np.minimum(np.hypot(u - p0x, v - p0y), np.hypot(u - p1x, v - p1y)) - width * 0.5
    return np.where(in_arc, d_ring, d_cap)


def sdf_tapered_capsule(u, v, ax, ay, bx, by, ra, rb):
    pax, pay = u - ax, v - ay
    bax, bay = bx - ax, by - ay
    h = np.clip((pax * bax + pay * bay) / (bax * bax + bay * bay), 0.0, 1.0)
    r = ra + (rb - ra) * h
    return np.hypot(pax - bax * h, pay - bay * h) - r


# ------------------------------------------------------- 平板玻璃主体 --
def composite_lens(bg, u, v, th):
    rr = np.hypot(u, v)
    inside = rr < R_DISK
    d_edge = R_DISK - rr  # 内侧到外沿距离
    p = np.clip(d_edge / BEVEL_W, 0.0, 1.0)
    # 接近直线的斜面（两端略圆）：外沿 → 顶面的过渡更利落，像切割玻璃而非软胶
    p_s = p * p * (3.0 - 2.0 * p)
    prof = 0.35 * p + 0.65 * p_s
    dp = 0.35 + 0.65 * (6.0 * p * (1.0 - p))
    dh_dd = THICK * dp / BEVEL_W
    safe_r = np.maximum(rr, 1e-3)
    nx = dh_dd * (u / safe_r) * inside
    ny = dh_dd * (v / safe_r) * inside
    nz = 1.0 / np.sqrt(1.0 + nx * nx + ny * ny)
    nx *= nz
    ny *= nz

    # 圆盘遮罩（1px 抗锯齿）
    disc_a = np.clip(0.5 - (rr - R_DISK), 0.0, 1.0).astype(np.float32)

    # 投影（仅作用于玻璃外的背景；玻璃内部透出的是未被自身阴影压暗的背景）
    # 近影 + 远影双层，形成贴地与悬浮的层次
    sh_near = gaussian_filter(np.clip(0.5 - (np.hypot(u, v - 9.0) - R_DISK), 0.0, 1.0), sigma=11.0 * SS)
    sh_far = gaussian_filter(np.clip(0.5 - (np.hypot(u, v - th["shadow_dy"]) - R_DISK), 0.0, 1.0), sigma=th["shadow_sigma"] * SS)
    sh_a = th["shadow_near"] * sh_near + th["shadow"] * sh_far
    del sh_near, sh_far

    # 折射采样（带轻微色散，仅边缘倒角处产生偏移）
    K = 104.0
    MAG = 0.955  # 玻璃内背景整体放大 ~4.7%，边缘内外错位形成折射感
    su, sv = u * MAG, v * MAG
    refr = np.empty_like(bg)
    refr[..., 0] = bilinear(bg, su - nx * K * 0.965, sv - ny * K * 0.965)[..., 0]
    g = bilinear(bg, su - nx * K, sv - ny * K)
    refr[..., 1] = g[..., 1]
    b = bilinear(bg, su - nx * K * 1.035, sv - ny * K * 1.035)
    refr[..., 2] = b[..., 2]
    del g, b

    # 玻璃吸收（中心厚 → 颜色略深、略饱和）
    thick = 0.25 + 0.75 * prof
    absorb = np.array(th["absorb"], dtype=np.float32)
    trans = np.exp(-absorb[None, None, :] * thick[..., None])
    body = refr * trans * th["glass_gain"]

    # 轻微内部散射，让形体更「实」
    frost = srgb_to_lin(th["frost"])
    fmix = (th["frost_mix"] * (0.45 + 0.55 * prof))[..., None]
    body = body * (1.0 - fmix) + frost.reshape(1, 1, 3) * fmix

    # 菲涅尔反射 + 环境
    rx = 2.0 * nz * nx
    ry = 2.0 * nz * ny
    rz = 2.0 * nz * nz - 1.0
    sky = smoothstep(0.02, 0.92, -ry)
    spec = np.clip(rx * LX + ry * LY + rz * LZ, 0.0, 1.0) ** 50.0
    env_sky = np.array(th["env_sky"], dtype=np.float32)
    env = (sky * th["env_sky_w"])[..., None] * env_sky.reshape(1, 1, 3)
    env = env + (spec * th["spec_w"])[..., None]
    fres = th["fresnel_min"] + (1.0 - th["fresnel_min"]) * np.power(
        np.clip(1.0 - nz, 0.0, 1.0), th["fresnel_pow"]
    )
    fres = np.clip(fres * 1.1, 0.0, 1.0)
    glass = body * (1.0 - fres)[..., None] + env * fres[..., None]

    # 玻璃体积感：受光侧（左上）透射更亮，背光侧（右下）略沉 —— 乘性，保持色相
    dir_top = np.clip(((-u) * 0.42 + (-v) * 0.91) / safe_r, 0.0, 1.0)
    vol = 0.905 + 0.155 * np.power(dir_top, 1.4)
    glass = glass * vol[..., None]

    # 内部透光感：中心略亮（同色系增益，避免去饱和）
    inner = np.exp(-((rr / (0.62 * R_DISK)) ** 2))
    glass = glass * (1.0 + inner[..., None] * np.array(th["gain_inner"], dtype=np.float32))

    # 弯月形环境反射带：沿左上内侧的一条柔和弧形高光
    cres = np.exp(-(((rr - 0.79 * R_DISK) / (0.12 * R_DISK)) ** 2)) * smoothstep(0.15, 0.88, dir_top)
    glass = glass + (cres * th["crescent"])[..., None].astype(np.float32) * np.array([0.82, 0.93, 1.0], dtype=np.float32)

    # 右下内缘的反弹反光（窄而弱），读出玻璃厚度
    dir_bot = np.clip((u * 0.55 + v * 0.75) / safe_r, 0.0, 1.0)
    rebound = np.exp(-(((rr - 0.875 * R_DISK) / (0.045 * R_DISK)) ** 2)) * smoothstep(0.35, 0.95, dir_bot)
    glass = glass + (rebound * th["rebound"])[..., None].astype(np.float32) * np.array([0.55, 0.78, 1.0], dtype=np.float32)

    # 顶面极轻的斜向提亮
    g = np.clip(0.5 - (u * 0.45 + v * 0.55) / 640.0, 0.0, 1.0)
    face = smoothstep(0.45, 1.0, prof)
    sheen = th["top_sheen"] * (0.30 + 0.70 * g) * face
    glass = glass + sheen[..., None].astype(np.float32) * np.array([0.86, 0.94, 1.0], dtype=np.float32)

    # 边缘 AO（右下更暗）+ 厚度
    side_shadow = smoothstep(-0.25, 0.95, (u * 0.55 + v * 0.75) / safe_r)
    ao = np.exp(-np.clip(d_edge, 0.0, None) / 30.0)
    glass = glass * (1.0 - th["ao_w"] * ao * (0.30 + 0.70 * side_shadow))[..., None]

    # 边缘高光层次：最外沿细亮线 → 厚度暗带 → 内侧受光反射带
    side_light = np.clip(((-u) * 0.55 + (-v) * 0.75) / safe_r, 0.0, 1.0)
    # ① 厚度暗带（距外沿 3~9px，受光侧弱、背光侧强）
    thickness = np.exp(-(((d_edge - 5.0) / 3.2) ** 2)) * (0.45 + 0.55 * side_shadow)
    glass = glass * (1.0 - th["thickness_shade"] * thickness)[..., None]
    # ② 内侧受光反射带
    rim_wide = np.exp(-(((d_edge - 9.5) / 4.5) ** 2)) * (0.04 + 0.96 * side_light)
    glass = glass + (rim_wide * th["rim_w"])[..., None] * np.array([0.88, 0.95, 1.0], dtype=np.float32)
    # ③ 最外沿细亮线（玻璃切边）
    rim_thin = np.exp(-(((d_edge - 1.1) / 0.85) ** 2)) * (0.05 + 0.95 * side_light)
    glass = glass + (rim_thin * th["rim2_w"])[..., None]

    bg_shadowed = bg * (1.0 - np.clip(sh_a, 0.0, 0.95))[..., None]
    out = bg_shadowed * (1.0 - disc_a)[..., None] + glass * disc_a[..., None]
    return out.astype(np.float32)


# ----------------------------------------------------- 白色玻璃图案层 --
def draw_glyph(out, u, v, sdf, th, opacity=1.0, bevel=7.0, shadow=1.0, grad_top=True, hi_boost=0.0):
    """把 SDF 形状作为带倒角的白色玻璃浮雕合成进画面（线性空间）。"""
    a = np.clip((0.5 - sdf) / 0.8, 0.0, 1.0).astype(np.float32)
    if not a.any():
        return out

    # 柔和投影（向右下偏移）
    sh = gaussian_filter(a, sigma=7.0 * SS)
    sh = np.roll(sh, int(round(5.0 * SS)), axis=0)
    sh = np.roll(sh, int(round(2.0 * SS)), axis=1)
    out = out * (1.0 - th["glyph_shadow"] * shadow * sh)[..., None]
    del sh

    # 倒角受光：SDF 梯度方向即斜面外法线
    gy, gx = np.gradient(sdf)
    gl = np.hypot(gx, gy) + 1e-6
    gxn, gyn = gx / gl, gy / gl
    band = np.exp(-((sdf + bevel * 0.45) / (bevel * 0.55)) ** 2)
    lit = gxn * L2X + gyn * L2Y
    hi = smoothstep(0.10, 0.95, lit) * band
    lo = smoothstep(0.10, 0.95, -lit) * band

    base = srgb_to_lin(th["glyph"])
    col = base.reshape(1, 1, 3) * np.ones_like(out)
    if grad_top:
        g = np.clip(0.5 - (u * 0.45 + v * 0.55) / 420.0, 0.0, 1.0)
        col = col * (0.93 + 0.12 * g)[..., None]
    col = col + (hi * (0.20 + hi_boost))[..., None]
    col = col * (1.0 - 0.06 * lo)[..., None]

    op = (a * opacity)[..., None]
    out = out * (1.0 - op) + col * op
    return out.astype(np.float32)


def add_glyphs(out, u, v, th):
    # 速度表弧（高亮，圆角端点）
    s_arc = sdf_arc(u, v, ARC_R, ARC_W, ARC_A0, ARC_A1)
    out = draw_glyph(out, u, v, s_arc, th, opacity=th["arc_op"] * th["glyph_op"], bevel=6.0, shadow=0.85, hi_boost=th["arc_hi"])

    # 弧内侧刻度
    s_ticks = np.full_like(u, 1e6)
    for i in range(TICK_N):
        ang = math.radians(ARC_A0 + (ARC_A1 - ARC_A0) % 360.0 * i / (TICK_N - 1))
        cx, cy = math.cos(ang), math.sin(ang)
        s_ticks = np.minimum(
            s_ticks,
            sdf_tapered_capsule(u, v, cx * TICK_R0, cy * TICK_R0, cx * TICK_R1, cy * TICK_R1, TICK_W * 0.5, TICK_W * 0.5),
        )
    out = draw_glyph(out, u, v, s_ticks, th, opacity=th["tick_op"] * th["glyph_op"], bevel=3.5, shadow=0.4)

    # 指针（锥形胶囊，指向右上）
    ang = math.radians(NEEDLE_ANGLE)
    tipx = math.cos(ang) * NEEDLE_LEN
    tipy = math.sin(ang) * NEEDLE_LEN
    s_needle = sdf_tapered_capsule(u, v, 0.0, 0.0, tipx, tipy, NEEDLE_R0, NEEDLE_R1)
    out = draw_glyph(out, u, v, s_needle, th, opacity=0.99 * th["glyph_op"], bevel=6.5, shadow=0.95)

    # 轴心（圆帽）
    s_hub = sdf_circle(u, v, 0.0, 0.0, HUB_R)
    out = draw_glyph(out, u, v, s_hub, th, opacity=1.0 * th["glyph_op"], bevel=8.0, shadow=1.0)
    return out


def add_surface_sheen(out, u, v, th):
    """最上层的玻璃表面反射：让符号看起来位于玻璃之下/之内。"""
    rr = np.hypot(u, v)
    safe_r = np.maximum(rr, 1e-3)
    disc_a = np.clip(0.5 - (rr - R_DISK), 0.0, 1.0)
    dir_top = np.clip(((-u) * 0.42 + (-v) * 0.91) / safe_r, 0.0, 1.0)
    # 左上大弧面柔光
    cres = np.exp(-(((rr - 0.80 * R_DISK) / (0.11 * R_DISK)) ** 2)) * smoothstep(0.30, 0.95, dir_top)
    out = out + (cres * th["surface_sheen"] * disc_a)[..., None].astype(np.float32) * np.array([0.80, 0.92, 1.0], dtype=np.float32)
    return out


# ------------------------------------------------------------------ 渲染 --
def render(theme_name: str):
    th = THEMES[theme_name]
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    u = (xx + 0.5) / SS - CENTER
    v = (yy + 0.5) / SS - CENTER
    del xx, yy

    out = make_background(u, v, th)
    out = composite_lens(out, u, v, th)
    out = add_glyphs(out, u, v, th)
    out = add_surface_sheen(out, u, v, th)

    # 转回 sRGB 并加极轻微抖动防止渐变色带
    srgb = lin_to_srgb(out)
    rng = np.random.default_rng(20261216)
    srgb = srgb + (rng.random(srgb.shape, dtype=np.float32) - 0.5) * (0.9 / 255.0)
    srgb = np.clip(srgb, 0.0, 1.0)
    img = Image.fromarray((srgb * 255.0 + 0.5).astype(np.uint8), "RGB")
    if SS != 1:
        img = img.resize((SIZE, SIZE), Image.LANCZOS)
    return img


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "design")
    out_dir = os.path.abspath(out_dir)
    os.makedirs(out_dir, exist_ok=True)
    for name in ("light", "dark"):
        img = render(name)
        path = os.path.join(out_dir, f"icon-{name}.png")
        img.save(path, "PNG", optimize=True)
        img.resize((96, 96), Image.LANCZOS).save(os.path.join(out_dir, f"preview-{name}-96.png"))
        img.resize((40, 40), Image.LANCZOS).save(os.path.join(out_dir, f"preview-{name}-40.png"))
        print("wrote", path, img.size)


if __name__ == "__main__":
    main()
