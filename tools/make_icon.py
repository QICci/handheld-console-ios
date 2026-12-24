"""生成设备控制台 App 图标（1024x1024 PNG，无透明）。"""
from PIL import Image, ImageDraw

S = 1024
img = Image.new("RGB", (S, S), (18, 42, 92))
d = ImageDraw.Draw(img)

# 渐变背景
top = (24, 66, 170)
bot = (20, 150, 138)
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
    d.line([(0, y), (S, y)], fill=c)

# 背景光晕
for r, alpha in [(420, 26), (360, 22), (300, 18)]:
    overlay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    od = ImageDraw.Draw(overlay)
    od.ellipse([S // 2 - r, S // 2 - r - 40, S // 2 + r, S // 2 + r - 40], fill=(255, 255, 255, alpha))
    img = Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")
d = ImageDraw.Draw(img)

# 掌机机身阴影
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sd = ImageDraw.Draw(shadow)
sd.rounded_rectangle([242, 330, 802, 744], radius=68, fill=(0, 0, 0, 90))
shadow = shadow.filter(ImageFilter.GaussianBlur(26)) if False else shadow
img.paste(Image.alpha_composite(img.convert("RGBA"), shadow).convert("RGB"), (0, 0))
d = ImageDraw.Draw(img)

# 机身
d.rounded_rectangle([232, 300, 792, 724], radius=64, fill=(246, 250, 255))
d.rounded_rectangle([232, 300, 792, 724], radius=64, outline=(210, 224, 245), width=4)

# 屏幕
d.rounded_rectangle([270, 336, 754, 556], radius=26, fill=(11, 22, 38))
# 屏幕内容：命令行提示
d.text((316, 402), ">_", fill=(70, 230, 200))
d.rounded_rectangle([378, 430, 392, 452], radius=3, fill=(70, 230, 200))
d.rounded_rectangle([316, 492, 560, 508], radius=8, fill=(38, 70, 110))
d.rounded_rectangle([316, 520, 480, 536], radius=8, fill=(30, 56, 90))

# 十字键
cx, cy = 352, 636
d.rounded_rectangle([cx - 22, cy - 62, cx + 22, cy + 62], radius=14, fill=(36, 58, 96))
d.rounded_rectangle([cx - 62, cy - 22, cx + 62, cy + 22], radius=14, fill=(36, 58, 96))
d.ellipse([cx - 9, cy - 9, cx + 9, cy + 9], fill=(120, 150, 190))

# 按钮
d.ellipse([636, 592, 690, 646], fill=(38, 122, 235))
d.ellipse([700, 640, 754, 694], fill=(34, 190, 170))

# 顶部装饰：小圆点
for i, c in enumerate([(255, 120, 120), (255, 210, 90), (120, 230, 140)]):
    d.ellipse([270 + i * 34, 272, 290 + i * 34, 292], fill=c)

img.save(r"C:\Users\Likka\Documents\deepseek-harness\default-workspace\handheld-console-ios\HandheldConsole\Assets.xcassets\AppIcon.appiconset\icon-1024.png")
print("icon saved")
