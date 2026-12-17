$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($scriptDir)) { $scriptDir = (Get-Location).Path }

$csPath      = Join-Path $scriptDir "ArcStudio_v2_temp.cs"
$exePath     = Join-Path $scriptDir "ArcStudio.exe"
$iconPngPath = Join-Path $scriptDir "icon.png"
$iconIcoPath = Join-Path $scriptDir "ArcStudio_v2_temp.ico"

# 起動中の ArcStudio があれば終了させる
$running = Get-Process -Name "ArcStudio" -ErrorAction SilentlyContinue
if ($running) {
    Write-Host "起動中の ArcStudio.exe を終了しています..." -ForegroundColor Yellow
    $running | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 400
}

# csc.exe を探す
$cscPath = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $cscPath)) {
    $cscPath = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe"
}
if (-not (Test-Path $cscPath)) {
    Write-Host "エラー: .NET Framework の csc.exe が見つかりません。" -ForegroundColor Red
    exit 1
}

# icon.png があれば .exe 用に 256x256 PNG-in-ICO を一時生成
$useIco = $false
if (Test-Path $iconPngPath) {
    try {
        Add-Type -AssemblyName System.Drawing
        $srcImg = [System.Drawing.Image]::FromFile($iconPngPath)
        $bmp = New-Object System.Drawing.Bitmap 256, 256
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.DrawImage($srcImg, 0, 0, 256, 256)
        $g.Dispose()
        $srcImg.Dispose()

        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $pngBytes = $ms.ToArray()
        $ms.Dispose()

        $fs = New-Object System.IO.FileStream($iconIcoPath, [System.IO.FileMode]::Create)
        $bw = New-Object System.IO.BinaryWriter($fs)
        # ICONDIR
        $bw.Write([UInt16]0)
        $bw.Write([UInt16]1)
        $bw.Write([UInt16]1)
        # ICONDIRENTRY (0,0 = 256x256)
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([Byte]0)
        $bw.Write([UInt16]1)
        $bw.Write([UInt16]32)
        $bw.Write([UInt32]$pngBytes.Length)
        $bw.Write([UInt32]22)
        $bw.Write($pngBytes)
        $bw.Flush()
        $bw.Close()
        $fs.Close()
        $useIco = $true
        Write-Host "icon.png を .exe アイコンに変換しました。" -ForegroundColor Cyan
    } catch {
        Write-Host "警告: icon.png の変換をスキップしました: $($_.Exception.Message)" -ForegroundColor Yellow
        $useIco = $false
    }
}

$csCode = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace ArcStudioApp
{
    static class Program
    {
        [STAThread]
        static void Main()
        {
            // TLS 1.2 を有効化
            try { ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls; }
            catch { }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            AppDataStore.Init();
            AppSettings settings = AppDataStore.LoadSettings();
            UiTheme.ApplySettings(settings);

            using (SplashForm splash = new SplashForm())
            {
                splash.ShowDialog();
            }

            Application.Run(new MainForm(settings));
        }
    }

    // ==================== データモデル ====================

    public class AppSettings
    {
        public string UiFontName = "Yu Gothic UI";
        public float UiFontSize = 9.0f;
        public string EditorFontName = "Consolas";
        public float EditorFontSize = 10.5f;
        public string BgImagePath = "";
        public int BgOpacity = 30;
        public bool AnimEnabled = true;
        public double AnimStep = 0.14; // 0.08=ゆっくり / 0.14=普通 / 0.24=速い
        public string ApiKey = "";
        public string DefaultModel = "gemini-4-hydrogen";
        public string AiStyle = "標準"; // 標準 / 簡潔 / 丁寧に解説 / コメントだけ
        public string LastFolder = "";

        public void Normalize()
        {
            if (string.IsNullOrEmpty(UiFontName)) UiFontName = "Yu Gothic UI";
            if (UiFontSize < 7.5f || UiFontSize > 16.0f) UiFontSize = 9.0f;
            if (string.IsNullOrEmpty(EditorFontName)) EditorFontName = "Consolas";
            if (EditorFontSize < 7.5f || EditorFontSize > 26.0f) EditorFontSize = 10.5f;
            if (BgImagePath == null) BgImagePath = "";
            if (BgOpacity < 0) BgOpacity = 0;
            if (BgOpacity > 100) BgOpacity = 100;
            if (AnimStep < 0.05 || AnimStep > 0.5) AnimStep = 0.14;
            if (ApiKey == null) ApiKey = "";
            if (string.IsNullOrEmpty(DefaultModel)) DefaultModel = "gemini-4-hydrogen";
            if (string.IsNullOrEmpty(AiStyle)) AiStyle = "標準";
            if (LastFolder == null) LastFolder = "";
        }
    }

    public class FavoriteItem
    {
        public string Id = "";
        public string Title = "";
        public string Language = "Luau";
        public string Source = "Local";
        public string Content = "";
        public string CreatedAt = "";
    }

    public class UsageData
    {
        public string DateKey = "";
        public Dictionary<string, int> DailyCounts = new Dictionary<string, int>();
        public Dictionary<string, List<long>> RecentTicks = new Dictionary<string, List<long>>();
        public int LocalRpmLimit = 5;
    }

    public class TabState
    {
        public string Title = "untitled.luau";
        public string FilePath = "";
        public string Language = "Luau";
        public string Content = "";
        public int CursorPos = 0;
        public bool IsDirty = false;
    }

    public class SessionData
    {
        public int ActiveIndex = 0;
        public List<TabState> Tabs = new List<TabState>();
    }

    public static class AppDataStore
    {
        public static string DataDir = "";
        public static string SettingsPath = "";
        public static string FavoritesPath = "";
        public static string UsagePath = "";
        public static string SessionPath = "";

        public static void Init()
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string candidate = Path.Combine(baseDir, "data");
            try
            {
                if (!Directory.Exists(candidate)) Directory.CreateDirectory(candidate);
                string testFile = Path.Combine(candidate, ".write_test");
                File.WriteAllText(testFile, "ok");
                File.Delete(testFile);
                DataDir = candidate;
            }
            catch
            {
                DataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ArcStudio");
                if (!Directory.Exists(DataDir)) Directory.CreateDirectory(DataDir);
            }

            SettingsPath = Path.Combine(DataDir, "settings.json");
            FavoritesPath = Path.Combine(DataDir, "favorites.json");
            UsagePath = Path.Combine(DataDir, "usage.json");
            SessionPath = Path.Combine(DataDir, "session.json");
        }

        private static JavaScriptSerializer CreateSerializer()
        {
            JavaScriptSerializer js = new JavaScriptSerializer();
            js.MaxJsonLength = 25 * 1024 * 1024;
            return js;
        }

        public static AppSettings LoadSettings()
        {
            try
            {
                if (File.Exists(SettingsPath))
                {
                    string json = File.ReadAllText(SettingsPath, Encoding.UTF8);
                    AppSettings s = CreateSerializer().Deserialize<AppSettings>(json);
                    if (s != null) { s.Normalize(); return s; }
                }
            }
            catch { }
            return new AppSettings();
        }

        public static void SaveSettings(AppSettings s)
        {
            try
            {
                s.Normalize();
                File.WriteAllText(SettingsPath, CreateSerializer().Serialize(s), new UTF8Encoding(true));
            }
            catch { }
        }

        public static List<FavoriteItem> LoadFavorites()
        {
            try
            {
                if (File.Exists(FavoritesPath))
                {
                    string json = File.ReadAllText(FavoritesPath, Encoding.UTF8);
                    List<FavoriteItem> list = CreateSerializer().Deserialize<List<FavoriteItem>>(json);
                    if (list != null) return list;
                }
            }
            catch { }
            return new List<FavoriteItem>();
        }

        public static void SaveFavorites(List<FavoriteItem> list)
        {
            try
            {
                File.WriteAllText(FavoritesPath, CreateSerializer().Serialize(list), new UTF8Encoding(true));
            }
            catch { }
        }

        public static UsageData LoadUsage()
        {
            UsageData u = null;
            try
            {
                if (File.Exists(UsagePath))
                {
                    string json = File.ReadAllText(UsagePath, Encoding.UTF8);
                    u = CreateSerializer().Deserialize<UsageData>(json);
                }
            }
            catch { }
            if (u == null) u = new UsageData();
            if (u.DailyCounts == null) u.DailyCounts = new Dictionary<string, int>();
            if (u.RecentTicks == null) u.RecentTicks = new Dictionary<string, List<long>>();
            string today = DateTime.Now.ToString("yyyy-MM-dd");
            if (u.DateKey != today)
            {
                u.DateKey = today;
                u.DailyCounts.Clear();
            }
            if (u.LocalRpmLimit <= 0) u.LocalRpmLimit = 5;
            return u;
        }

        public static void SaveUsage(UsageData u)
        {
            try
            {
                File.WriteAllText(UsagePath, CreateSerializer().Serialize(u), new UTF8Encoding(true));
            }
            catch { }
        }

        public static SessionData LoadSession()
        {
            try
            {
                if (File.Exists(SessionPath))
                {
                    string json = File.ReadAllText(SessionPath, Encoding.UTF8);
                    SessionData d = CreateSerializer().Deserialize<SessionData>(json);
                    if (d != null && d.Tabs != null && d.Tabs.Count > 0) return d;
                }
            }
            catch { }
            return null;
        }

        public static void SaveSession(SessionData d)
        {
            try
            {
                File.WriteAllText(SessionPath, CreateSerializer().Serialize(d), new UTF8Encoding(true));
            }
            catch { }
        }
    }

    // ==================== テーマ & 描画ヘルパー ====================

    public static class UiTheme
    {
        public static readonly Color BaseBg      = Color.FromArgb(12, 15, 24);
        public static readonly Color CardBg      = Color.FromArgb(19, 23, 38);
        public static readonly Color CardBgAlt   = Color.FromArgb(15, 19, 31);
        public static readonly Color InputBg     = Color.FromArgb(24, 29, 46);
        public static readonly Color BorderColor = Color.FromArgb(46, 56, 86);
        public static readonly Color BorderLight = Color.FromArgb(72, 86, 130);
        public static readonly Color TextPrimary = Color.FromArgb(234, 239, 250);
        public static readonly Color TextMuted   = Color.FromArgb(148, 158, 186);
        public static readonly Color Accent      = Color.FromArgb(98, 108, 235);
        public static readonly Color AccentBlue  = Color.FromArgb(64, 124, 255);
        public static readonly Color AccentGold  = Color.FromArgb(168, 126, 46);
        public static readonly Color AccentTeal  = Color.FromArgb(46, 108, 92);
        public static readonly Color AccentRose  = Color.FromArgb(124, 68, 96);

        public static string UiFontName = "Yu Gothic UI";
        public static float UiFontSize = 9.0f;
        public static string EditorFontName = "Consolas";
        public static float EditorFontSize = 10.5f;

        public static Bitmap RawBgImage = null;
        public static Bitmap PreBlendedBg = null;
        public static string LoadedBgPath = "";
        public static int BgOpacity = 30;
        public static Size LastBgSize = Size.Empty;

        public static Font SafeFont(string name, float size, FontStyle style)
        {
            if (size < 6.0f) size = 6.0f;
            try
            {
                using (FontFamily ff = new FontFamily(name))
                {
                    if (ff.IsStyleAvailable(style)) return new Font(ff, size, style);
                    if (ff.IsStyleAvailable(FontStyle.Regular)) return new Font(ff, size, FontStyle.Regular);
                }
            }
            catch { }
            try { return new Font("Yu Gothic UI", size, style); }
            catch { return new Font(FontFamily.GenericSansSerif, size, FontStyle.Regular); }
        }

        public static Font SafeMonoFont(string name, float size, FontStyle style)
        {
            if (size < 6.0f) size = 6.0f;
            try
            {
                using (FontFamily ff = new FontFamily(name))
                {
                    if (ff.IsStyleAvailable(style)) return new Font(ff, size, style);
                    if (ff.IsStyleAvailable(FontStyle.Regular)) return new Font(ff, size, style);
                }
            }
            catch { }
            try { return new Font("Consolas", size, FontStyle.Regular); }
            catch { return new Font(FontFamily.GenericMonospace, size, FontStyle.Regular); }
        }

        public static void ApplySettings(AppSettings s)
        {
            UiFontName = s.UiFontName;
            UiFontSize = s.UiFontSize;
            EditorFontName = s.EditorFontName;
            EditorFontSize = s.EditorFontSize;
            BgOpacity = s.BgOpacity;

            if (s.BgImagePath != LoadedBgPath)
            {
                LoadedBgPath = s.BgImagePath;
                if (RawBgImage != null) { RawBgImage.Dispose(); RawBgImage = null; }
                if (PreBlendedBg != null) { PreBlendedBg.Dispose(); PreBlendedBg = null; }
                LastBgSize = Size.Empty;

                if (!string.IsNullOrEmpty(LoadedBgPath) && File.Exists(LoadedBgPath))
                {
                    try
                    {
                        byte[] bytes = File.ReadAllBytes(LoadedBgPath);
                        using (MemoryStream ms = new MemoryStream(bytes))
                        using (Image img = Image.FromStream(ms))
                        {
                            RawBgImage = new Bitmap(img);
                        }
                    }
                    catch
                    {
                        RawBgImage = null;
                    }
                }
            }
            else if (PreBlendedBg != null)
            {
                PreBlendedBg.Dispose();
                PreBlendedBg = null;
                LastBgSize = Size.Empty;
            }
        }

        public static void EnsurePreBlended(Size targetSize)
        {
            if (RawBgImage == null || BgOpacity <= 0 || targetSize.Width <= 4 || targetSize.Height <= 4)
            {
                if (PreBlendedBg != null) { PreBlendedBg.Dispose(); PreBlendedBg = null; }
                LastBgSize = Size.Empty;
                return;
            }
            if (PreBlendedBg != null && LastBgSize == targetSize) return;

            if (PreBlendedBg != null) { PreBlendedBg.Dispose(); PreBlendedBg = null; }
            Bitmap bmp = new Bitmap(targetSize.Width, targetSize.Height, PixelFormat.Format24bppRgb);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.Clear(BaseBg);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;

                float scaleX = (float)targetSize.Width / RawBgImage.Width;
                float scaleY = (float)targetSize.Height / RawBgImage.Height;
                float scale = Math.Max(scaleX, scaleY);
                float drawW = RawBgImage.Width * scale;
                float drawH = RawBgImage.Height * scale;
                float drawX = (targetSize.Width - drawW) / 2f;
                float drawY = (targetSize.Height - drawH) / 2f;

                ColorMatrix cm = new ColorMatrix();
                cm.Matrix33 = Math.Max(0f, Math.Min(1f, BgOpacity / 100f));
                using (ImageAttributes ia = new ImageAttributes())
                {
                    ia.SetColorMatrix(cm, ColorMatrixFlag.Default, ColorAdjustType.Bitmap);
                    g.DrawImage(
                        RawBgImage,
                        new Rectangle((int)drawX, (int)drawY, (int)drawW, (int)drawH),
                        0, 0, RawBgImage.Width, RawBgImage.Height,
                        GraphicsUnit.Pixel,
                        ia);
                }
            }
            PreBlendedBg = bmp;
            LastBgSize = targetSize;
        }

        public static Point OffsetInRoot(Control ctrl, Form root)
        {
            int x = 0;
            int y = 0;
            Control cur = ctrl;
            while (cur != null && cur != root)
            {
                x += cur.Left;
                y += cur.Top;
                cur = cur.Parent;
            }
            return new Point(x, y);
        }

        public static void PaintBackdrop(Graphics g, Control ctrl, Rectangle clipRect)
        {
            Form root = ctrl.FindForm();
            if (root != null && RawBgImage != null && BgOpacity > 0)
            {
                EnsurePreBlended(root.ClientSize);
                if (PreBlendedBg != null)
                {
                    Point off = OffsetInRoot(ctrl, root);
                    Rectangle src = new Rectangle(off.X + clipRect.X, off.Y + clipRect.Y, clipRect.Width, clipRect.Height);
                    g.DrawImage(PreBlendedBg, clipRect, src, GraphicsUnit.Pixel);
                    return;
                }
            }
            using (SolidBrush br = new SolidBrush(BaseBg))
            {
                g.FillRectangle(br, clipRect);
            }
        }

        public static Color Blend(Color baseCol, Color overlay, int alpha)
        {
            if (alpha >= 255) return Color.FromArgb(255, overlay.R, overlay.G, overlay.B);
            if (alpha <= 0) return baseCol;
            float a = alpha / 255f;
            int r = (int)(overlay.R * a + baseCol.R * (1f - a));
            int g = (int)(overlay.G * a + baseCol.G * (1f - a));
            int b = (int)(overlay.B * a + baseCol.B * (1f - a));
            return Color.FromArgb(255, Math.Max(0, Math.Min(255, r)), Math.Max(0, Math.Min(255, g)), Math.Max(0, Math.Min(255, b)));
        }
    }

    public static class UiHelper
    {
        public static GraphicsPath CreateRoundPath(Rectangle rect, int radius)
        {
            GraphicsPath path = new GraphicsPath();
            if (rect.Width <= 0 || rect.Height <= 0) return path;
            int d = radius * 2;
            if (d <= 0) { path.AddRectangle(rect); return path; }
            if (d > rect.Width) d = rect.Width;
            if (d > rect.Height) d = rect.Height;

            path.AddArc(rect.X, rect.Y, d, d, 180, 90);
            path.AddArc(rect.Right - d, rect.Y, d, d, 270, 90);
            path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
            path.AddArc(rect.X, rect.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }
    }

    // ==================== カスタムコントロール ====================

    public class RoundedPanel : Panel
    {
        public int CornerRadius { get; set; }
        public Color FillColor { get; set; }
        public Color BorderColor { get; set; }
        public int BorderThickness { get; set; }
        public bool PaintWallpaperUnder { get; set; }

        public RoundedPanel()
        {
            CornerRadius = 10;
            FillColor = UiTheme.CardBg;
            BorderColor = UiTheme.BorderColor;
            BorderThickness = 1;
            PaintWallpaperUnder = true;

            this.SetStyle(
                ControlStyles.UserPaint |
                ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer |
                ControlStyles.ResizeRedraw, true);
            this.BackColor = UiTheme.CardBg;
            this.DoubleBuffered = true;
        }

        public Color GetEffectiveFillColor()
        {
            if (FillColor.A >= 255) return FillColor;
            return UiTheme.Blend(UiTheme.BaseBg, FillColor, FillColor.A);
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;

            if (PaintWallpaperUnder && this.Parent is Form)
            {
                UiTheme.PaintBackdrop(g, this, new Rectangle(0, 0, this.Width, this.Height));
            }
            else if (this.Parent is RoundedPanel)
            {
                RoundedPanel rp = (RoundedPanel)this.Parent;
                g.Clear(rp.GetEffectiveFillColor());
            }
            else if (PaintWallpaperUnder && UiTheme.RawBgImage != null && UiTheme.BgOpacity > 0)
            {
                UiTheme.PaintBackdrop(g, this, new Rectangle(0, 0, this.Width, this.Height));
            }
            else
            {
                g.Clear(UiTheme.BaseBg);
            }

            Rectangle rect = new Rectangle(0, 0, this.Width - 1, this.Height - 1);
            if (rect.Width > 2 && rect.Height > 2)
            {
                using (GraphicsPath path = UiHelper.CreateRoundPath(rect, CornerRadius))
                {
                    if (FillColor.A > 0)
                    {
                        using (SolidBrush br = new SolidBrush(FillColor))
                        {
                            g.FillPath(br, path);
                        }
                    }
                    if (BorderColor.A > 0 && BorderThickness > 0)
                    {
                        using (Pen pen = new Pen(BorderColor, BorderThickness))
                        {
                            g.DrawPath(pen, path);
                        }
                    }
                }
            }
        }
    }

    public class RoundedButton : Button
    {
        public int CornerRadius { get; set; }
        public Color NormalColor { get; set; }
        public Color HoverColor { get; set; }
        public Color PressColor { get; set; }
        public Color OutlineColor { get; set; }
        public TextFormatFlags AlignFlags { get; set; }
        public int TextPaddingLeft { get; set; }
        public bool IsActive { get; set; }
        public Color ActiveColor { get; set; }

        private bool isHover = false;
        private bool isDown = false;

        public RoundedButton()
        {
            CornerRadius = 8;
            NormalColor = Color.FromArgb(42, 49, 72);
            HoverColor = Color.FromArgb(62, 74, 108);
            PressColor = Color.FromArgb(34, 40, 60);
            ActiveColor = Color.FromArgb(56, 68, 122);
            OutlineColor = Color.Transparent;
            AlignFlags = TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis;
            TextPaddingLeft = 0;
            IsActive = false;

            this.SetStyle(
                ControlStyles.UserPaint |
                ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer |
                ControlStyles.ResizeRedraw, true);
            this.FlatStyle = FlatStyle.Flat;
            this.FlatAppearance.BorderSize = 0;
            this.BackColor = UiTheme.CardBg;
            this.ForeColor = UiTheme.TextPrimary;
            this.Font = UiTheme.SafeFont(UiTheme.UiFontName, UiTheme.UiFontSize, FontStyle.Bold);
            this.Cursor = Cursors.Hand;
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            isHover = true;
            this.Invalidate();
            base.OnMouseEnter(e);
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            isHover = false;
            isDown = false;
            this.Invalidate();
            base.OnMouseLeave(e);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            isDown = true;
            this.Invalidate();
            base.OnMouseDown(e);
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            isDown = false;
            this.Invalidate();
            base.OnMouseUp(e);
        }

        private Color GetCornerColor()
        {
            Control p = this.Parent;
            while (p != null)
            {
                RoundedPanel rp = p as RoundedPanel;
                if (rp != null && rp.FillColor.A > 0)
                {
                    return rp.GetEffectiveFillColor();
                }
                if (p.BackColor.A == 255 && p.BackColor != Color.Transparent)
                {
                    return p.BackColor;
                }
                p = p.Parent;
            }
            return UiTheme.CardBg;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;

            Control topCard = this.Parent;
            if (UiTheme.RawBgImage != null && UiTheme.BgOpacity > 0 && !(topCard is RoundedPanel))
            {
                UiTheme.PaintBackdrop(g, this, new Rectangle(0, 0, this.Width, this.Height));
            }
            else
            {
                g.Clear(GetCornerColor());
            }

            Color fill = IsActive ? ActiveColor : NormalColor;
            if (!this.Enabled) fill = Color.FromArgb(42, 46, 62);
            else if (isDown) fill = PressColor;
            else if (isHover) fill = HoverColor;

            Rectangle rect = new Rectangle(0, 0, this.Width - 1, this.Height - 1);
            if (rect.Width > 2 && rect.Height > 2)
            {
                using (GraphicsPath path = UiHelper.CreateRoundPath(rect, CornerRadius))
                {
                    if (fill.A > 0)
                    {
                        using (SolidBrush br = new SolidBrush(Color.FromArgb(255, fill.R, fill.G, fill.B)))
                        {
                            g.FillPath(br, path);
                        }
                    }
                    if (OutlineColor.A > 0)
                    {
                        using (Pen pen = new Pen(OutlineColor, 1))
                        {
                            g.DrawPath(pen, path);
                        }
                    }
                }
            }

            Rectangle textRect = new Rectangle(
                TextPaddingLeft,
                0,
                Math.Max(0, this.Width - TextPaddingLeft - 4),
                this.Height);
            Color tc = this.Enabled ? this.ForeColor : Color.FromArgb(140, 148, 170);
            TextRenderer.DrawText(g, this.Text, this.Font, textRect, tc, AlignFlags);
        }
    }

    public class RoundedGaugeBar : Control
    {
        public double Ratio { get; set; }
        public Color TrackColor { get; set; }
        public Color FillColor { get; set; }

        public RoundedGaugeBar()
        {
            Ratio = 0.0;
            TrackColor = Color.FromArgb(34, 40, 62);
            FillColor = Color.FromArgb(88, 128, 255);
            this.SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            this.Height = 8;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;

            Color bg = UiTheme.CardBgAlt;
            if (this.Parent is RoundedPanel) bg = ((RoundedPanel)this.Parent).GetEffectiveFillColor();
            g.Clear(bg);

            Rectangle tr = new Rectangle(0, 0, Math.Max(1, this.Width - 1), Math.Max(1, this.Height - 1));
            int rad = Math.Max(2, tr.Height / 2);
            using (GraphicsPath tp = UiHelper.CreateRoundPath(tr, rad))
            using (SolidBrush tb = new SolidBrush(TrackColor))
            {
                g.FillPath(tb, tp);
            }

            double clamped = Math.Max(0.0, Math.Min(1.0, Ratio));
            int fw = (int)(tr.Width * clamped);
            if (fw >= 4)
            {
                Rectangle fr = new Rectangle(0, 0, fw, tr.Height);
                Color fc = clamped >= 1.0 ? Color.FromArgb(228, 86, 102) : (clamped >= 0.75 ? Color.FromArgb(232, 174, 72) : FillColor);
                using (GraphicsPath fp = UiHelper.CreateRoundPath(fr, rad))
                using (SolidBrush fb = new SolidBrush(fc))
                {
                    g.FillPath(fb, fp);
                }
            }
        }
    }

    public class DarkComboBox : ComboBox
    {
        public DarkComboBox()
        {
            this.DropDownStyle = ComboBoxStyle.DropDownList;
            this.DrawMode = DrawMode.OwnerDrawFixed;
            this.FlatStyle = FlatStyle.Flat;
            this.BackColor = UiTheme.InputBg;
            this.ForeColor = UiTheme.TextPrimary;
            this.ItemHeight = 20;
        }

        protected override void OnDrawItem(DrawItemEventArgs e)
        {
            if (e.Index < 0) return;
            bool selected = (e.State & DrawItemState.Selected) == DrawItemState.Selected;
            Color bg = selected ? Color.FromArgb(62, 82, 146) : UiTheme.InputBg;
            using (SolidBrush br = new SolidBrush(bg))
            {
                e.Graphics.FillRectangle(br, e.Bounds);
            }
            string txt = this.GetItemText(this.Items[e.Index]);
            TextRenderer.DrawText(
                e.Graphics,
                txt,
                this.Font,
                new Rectangle(e.Bounds.X + 6, e.Bounds.Y, Math.Max(0, e.Bounds.Width - 10), e.Bounds.Height),
                UiTheme.TextPrimary,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    public class TransitionOverlay : Control
    {
        public Bitmap OldSnap = null;
        public Bitmap NewSnap = null;
        public float Progress = 0f;
        public int SlidePixels = 14;

        public TransitionOverlay()
        {
            this.SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);
            this.DoubleBuffered = true;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(UiTheme.BaseBg);

            float t = Math.Max(0f, Math.Min(1f, Progress));
            float eased = 1f - (1f - t) * (1f - t) * (1f - t);

            if (OldSnap != null)
            {
                g.DrawImageUnscaled(OldSnap, 0, 0);
            }
            if (NewSnap != null)
            {
                int offsetY = (int)((1f - eased) * SlidePixels);
                ColorMatrix cm = new ColorMatrix();
                cm.Matrix33 = eased;
                using (ImageAttributes ia = new ImageAttributes())
                {
                    ia.SetColorMatrix(cm, ColorMatrixFlag.Default, ColorAdjustType.Bitmap);
                    g.DrawImage(
                        NewSnap,
                        new Rectangle(0, offsetY, NewSnap.Width, NewSnap.Height),
                        0, 0, NewSnap.Width, NewSnap.Height,
                        GraphicsUnit.Pixel,
                        ia);
                }
            }
        }
    }

    public class LineNumberGutter : Control
    {
        public RichTextBox TargetEditor = null;

        public LineNumberGutter()
        {
            this.SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            this.BackColor = Color.FromArgb(16, 20, 32);
            this.ForeColor = Color.FromArgb(100, 114, 150);
            this.Width = 44;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(this.BackColor);
            if (TargetEditor == null || TargetEditor.IsDisposed) return;

            int firstIdx = TargetEditor.GetCharIndexFromPosition(new Point(0, 0));
            int firstLine = TargetEditor.GetLineFromCharIndex(firstIdx);
            int lastIdx = TargetEditor.GetCharIndexFromPosition(new Point(0, TargetEditor.ClientSize.Height));
            int lastLine = TargetEditor.GetLineFromCharIndex(lastIdx) + 1;
            int totalLines = Math.Max(1, TargetEditor.Lines.Length);
            if (lastLine > totalLines) lastLine = totalLines;

            Font f = TargetEditor.Font;
            for (int i = firstLine; i <= lastLine; i++)
            {
                int charIdx = TargetEditor.GetFirstCharIndexFromLine(i);
                if (charIdx < 0) continue;
                Point pos = TargetEditor.GetPositionFromCharIndex(charIdx);
                string numStr = (i + 1).ToString();
                Rectangle r = new Rectangle(0, pos.Y, this.Width - 8, f.Height + 2);
                TextRenderer.DrawText(g, numStr, f, r, this.ForeColor, TextFormatFlags.Right | TextFormatFlags.Top | TextFormatFlags.NoPadding);
            }
        }
    }

    // ==================== スプラッシュ画面 ====================

    public class SplashForm : Form
    {
        private System.Windows.Forms.Timer animTimer;
        private int phase = 0; // 0=fadeIn, 1=hold, 2=fadeOut
        private int holdCount = 0;
        private float progressVal = 0f;
        private ProgressBar fakeBar;

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        public SplashForm()
        {
            this.FormBorderStyle = FormBorderStyle.None;
            this.StartPosition = FormStartPosition.CenterScreen;
            this.Size = new Size(440, 230);
            this.BackColor = Color.FromArgb(14, 17, 29);
            this.ShowInTaskbar = false;
            this.Opacity = 0.0;
            this.DoubleBuffered = true;

            try
            {
                int pref = 2; // DWMWCP_ROUND
                DwmSetWindowAttribute(this.Handle, 33, ref pref, sizeof(int));
            }
            catch { }

            animTimer = new System.Windows.Forms.Timer();
            animTimer.Interval = 16;
            animTimer.Tick += AnimTimer_Tick;

            fakeBar = new ProgressBar();
            fakeBar.Visible = false;

            this.Shown += delegate
            {
                animTimer.Start();
            };
        }

        private void AnimTimer_Tick(object sender, EventArgs e)
        {
            if (phase == 0)
            {
                this.Opacity = Math.Min(1.0, this.Opacity + 0.08);
                progressVal = Math.Min(0.65f, progressVal + 0.045f);
                if (this.Opacity >= 1.0) phase = 1;
            }
            else if (phase == 1)
            {
                holdCount++;
                progressVal = Math.Min(1.0f, progressVal + 0.025f);
                if (holdCount >= 24) phase = 2;
            }
            else
            {
                this.Opacity = Math.Max(0.0, this.Opacity - 0.10);
                if (this.Opacity <= 0.0)
                {
                    animTimer.Stop();
                    animTimer.Dispose();
                    this.Close();
                    return;
                }
            }
            this.Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;

            Rectangle r = new Rectangle(0, 0, this.Width - 1, this.Height - 1);
            using (LinearGradientBrush bg = new LinearGradientBrush(r, Color.FromArgb(20, 24, 44), Color.FromArgb(12, 15, 25), 135f))
            {
                g.FillRectangle(bg, r);
            }
            using (Pen border = new Pen(Color.FromArgb(72, 86, 148), 1))
            {
                g.DrawRectangle(border, r);
            }

            using (Font titleFont = UiTheme.SafeFont("Segoe UI", 28f, FontStyle.Bold))
            using (Font subFont = UiTheme.SafeFont(UiTheme.UiFontName, 9.5f, FontStyle.Regular))
            using (SolidBrush white = new SolidBrush(UiTheme.TextPrimary))
            using (SolidBrush accent = new SolidBrush(Color.FromArgb(122, 134, 255)))
            using (SolidBrush muted = new SolidBrush(UiTheme.TextMuted))
            {
                g.DrawString("✦ ArcStudio", titleFont, white, new PointF(34, 56));
                g.DrawString("v2.1  —  Luau / C# / C++ / Python / Shell", subFont, accent, new PointF(40, 114));
                g.DrawString("ワークスペースを読み込んでいます...", subFont, muted, new PointF(40, 154));
            }

            Rectangle track = new Rectangle(40, 182, this.Width - 80, 6);
            using (GraphicsPath tp = UiHelper.CreateRoundPath(track, 3))
            using (SolidBrush tb = new SolidBrush(Color.FromArgb(34, 40, 64)))
            {
                g.FillPath(tb, tp);
            }
            int fw = (int)(track.Width * progressVal);
            if (fw >= 6)
            {
                Rectangle fill = new Rectangle(track.X, track.Y, fw, track.Height);
                using (GraphicsPath fp = UiHelper.CreateRoundPath(fill, 3))
                using (LinearGradientBrush fb = new LinearGradientBrush(fill, Color.FromArgb(98, 108, 245), Color.FromArgb(68, 178, 255), 0f))
                {
                    g.FillPath(fb, fp);
                }
            }
        }
    }

    // ==================== メイン画面 ====================

    public class MainForm : Form
    {
        private const string AppVersion = "2.1";
        private const string GitHubRepo = "renpu2011/ARC-Studio";

        private AppSettings appSettings;
        private List<FavoriteItem> favorites;
        private UsageData usageData;

        // Win32 Interop
        private const int WM_NCLBUTTONDOWN = 0xA1;
        private const int HT_CAPTION = 0x2;
        private const int WM_NCHITTEST = 0x84;
        private const int WM_SETREDRAW = 0x0B;
        private const int EM_GETSCROLLPOS = 0x04DD;
        private const int EM_SETSCROLLPOS = 0x04DE;

        [DllImport("user32.dll")]
        private static extern bool ReleaseCapture();
        [DllImport("user32.dll")]
        private static extern int SendMessage(IntPtr hWnd, int Msg, int wParam, int lParam);
        [DllImport("user32.dll", EntryPoint = "SendMessage")]
        private static extern IntPtr SendMessagePtr(IntPtr hWnd, int msg, IntPtr wParam, ref Point lParam);
        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool DestroyIcon(IntPtr handle);
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        // レイアウト主要コンテナ
        private Panel topBar;
        private RoundedButton btnBrandMenu;
        private PictureBox pbTopIcon;
        private Label lblSection;
        private RoundedButton btnToggleAi;
        private RoundedButton btnMin;
        private RoundedButton btnMax;
        private RoundedButton btnClose;

        private Panel statusBar;
        private Label lblStatusLeft;
        private Label lblStatusRight;

        private Panel bodyHost;
        private RoundedPanel sideCard;
        private RoundedPanel aiCard;
        private Panel centerHost;

        // 左サイドバー
        private TextBox sideSearchBox;
        private Label lblSavedCount;
        private FlowLayoutPanel sideListPanel;
        private RoundedButton btnNavHub;
        private RoundedButton btnNavFav;
        private RoundedButton btnNavHome;

        // 切替ページ
        private Panel editorPage;
        private Panel homePage;
        private Panel hubPage;
        private Panel favPage;
        private Control currentPage;
        private TransitionOverlay transOverlay;
        private System.Windows.Forms.Timer transTimer;

        // エディタ要素
        private List<TabState> openTabs = new List<TabState>();
        private int activeTabIndex = 0;
        private FlowLayoutPanel tabStrip;
        private DarkComboBox cbLang;
        private RoundedButton btnFavToggle;
        private RichTextBox editorBox;
        private LineNumberGutter lineGutter;
        private RoundedPanel findBar;
        private TextBox txtFind;
        private TextBox txtReplace;
        private Label lblFindCount;
        private bool isHighlighting = false;
        private bool isSwitchingTab = false;
        private System.Windows.Forms.Timer highlightTimer;

        // 下部ドロワー
        private RoundedButton btnTabOutput;
        private RoundedButton btnTabProblems;
        private RoundedButton btnTabTerminal;
        private RichTextBox outputBox;
        private ListBox problemsList;
        private Panel terminalPanel;
        private RichTextBox terminalOut;
        private TextBox terminalInput;
        private int outputCount = 0;
        private int problemsCount = 0;
        private int activeBottomTab = 0;

        // AI パネル要素
        private Label lblTestBadge;
        private DarkComboBox cbAiModel;
        private Label lblUsageDaily;
        private Label lblUsageRpm;
        private RoundedGaugeBar rpmGauge;
        private Label lblCountdown;
        private RichTextBox aiChatBox;
        private TextBox aiInputBox;
        private RoundedButton btnAiSend;

        // Home / 設定画面要素
        private DarkComboBox cbSetUiFont;
        private NumericUpDown numSetUiSize;
        private DarkComboBox cbSetEdFont;
        private NumericUpDown numSetEdSize;
        private Label lblSetBgFile;
        private TrackBar tbSetBgOpacity;
        private Label lblSetBgOpacityVal;
        private CheckBox chkSetAnim;
        private DarkComboBox cbSetAnimSpeed;
        private TextBox txtSetApiKey;
        private CheckBox chkShowApiKey;
        private DarkComboBox cbSetDefModel;
        private DarkComboBox cbSetAiStyle;

        // Script Hub 要素
        private TextBox hubSearchBox;
        private Label lblHubStatus;
        private FlowLayoutPanel hubResultsFlow;

        // Favorites 要素
        private FlowLayoutPanel favListFlow;

        // タイマー & ウィンドウ状態
        private System.Windows.Forms.Timer usageTimer;
        private System.Windows.Forms.Timer autoSaveTimer;
        private System.Windows.Forms.Timer fadeTimer;
        private FormWindowState lastWindowState = FormWindowState.Normal;
        private ContextMenuStrip brandMenu;

        private readonly string[] modelIds = new string[]
        {
            "gemini-4-hydrogen",
            "gemini-4-neon",
            "gemini-4-carbon",
            "gemini-3.5-flash-lite"
        };

        private readonly string[] aiStyleItems = new string[]
        {
            "標準",
            "簡潔",
            "丁寧に解説",
            "コメントだけ"
        };

        public MainForm(AppSettings settings)
        {
            this.appSettings = settings;
            this.favorites = AppDataStore.LoadFavorites();
            this.usageData = AppDataStore.LoadUsage();

            this.FormBorderStyle = FormBorderStyle.None;
            this.StartPosition = FormStartPosition.CenterScreen;
            this.Size = new Size(1260, 780);
            this.MinimumSize = new Size(1020, 620);
            this.Text = "ArcStudio v2.1";
            this.BackColor = UiTheme.BaseBg;
            this.ForeColor = UiTheme.TextPrimary;
            this.DoubleBuffered = true;
            this.KeyPreview = true;
            this.Opacity = 0.0;

            try
            {
                int pref = 2; // Windows 11 rounded corners
                DwmSetWindowAttribute(this.Handle, 33, ref pref, sizeof(int));
            }
            catch { }

            LoadAppIcon();
            BuildLayout();
            InitSessionTabs();
            RefreshSidebarList();
            RefreshFavoritesPage();
            SyncSettingsToUi();
            SyncAiModelUi();
            UpdateUsageUi();

            LogOutput("ArcStudio v2.1 を起動しました（言語: Luau / C# / C++ / Python / Shell 対応）。");

            highlightTimer = new System.Windows.Forms.Timer();
            highlightTimer.Interval = 220;
            highlightTimer.Tick += delegate
            {
                highlightTimer.Stop();
                ApplySyntaxHighlighting();
                RunProblemsCheck();
            };

            usageTimer = new System.Windows.Forms.Timer();
            usageTimer.Interval = 1000;
            usageTimer.Tick += delegate { UpdateUsageUi(); };
            usageTimer.Start();

            autoSaveTimer = new System.Windows.Forms.Timer();
            autoSaveTimer.Interval = 30000;
            autoSaveTimer.Tick += delegate { SaveSessionNow(); };
            autoSaveTimer.Start();

            this.Shown += delegate
            {
                this.Update();
                StartFadeIn(appSettings.AnimEnabled ? appSettings.AnimStep : 1.0);
            };

            this.Resize += delegate
            {
                if (this.WindowState != FormWindowState.Minimized)
                {
                    if (lastWindowState == FormWindowState.Minimized)
                    {
                        StartFadeIn(appSettings.AnimEnabled ? appSettings.AnimStep : 1.0);
                    }
                    if (UiTheme.RawBgImage != null && UiTheme.BgOpacity > 0)
                    {
                        this.Invalidate(true);
                    }
                    UpdateMaximizeGlyph();
                }
                lastWindowState = this.WindowState;
            };

            this.FormClosing += delegate
            {
                SaveSessionNow();
                AppDataStore.SaveSettings(appSettings);
                AppDataStore.SaveUsage(usageData);
                AppDataStore.SaveFavorites(favorites);
            };
        }

        // ==================== Win32 リサイズ ====================

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_NCHITTEST && this.WindowState == FormWindowState.Normal)
            {
                base.WndProc(ref m);
                int lp = m.LParam.ToInt32();
                int sx = (short)(lp & 0xFFFF);
                int sy = (short)((lp >> 16) & 0xFFFF);
                Point p = this.PointToClient(new Point(sx, sy));
                int edge = 6;

                bool left = p.X <= edge;
                bool right = p.X >= this.ClientSize.Width - edge;
                bool top = p.Y <= edge;
                bool bottom = p.Y >= this.ClientSize.Height - edge;

                if (top && left) { m.Result = (IntPtr)13; return; }
                if (top && right) { m.Result = (IntPtr)14; return; }
                if (bottom && left) { m.Result = (IntPtr)16; return; }
                if (bottom && right) { m.Result = (IntPtr)17; return; }
                if (left) { m.Result = (IntPtr)10; return; }
                if (right) { m.Result = (IntPtr)11; return; }
                if (top) { m.Result = (IntPtr)12; return; }
                if (bottom) { m.Result = (IntPtr)15; return; }
                return;
            }
            base.WndProc(ref m);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            UiTheme.PaintBackdrop(e.Graphics, this, e.ClipRectangle);
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            if (keyData == (Keys.Control | Keys.S)) { SaveCurrentTab(); return true; }
            if (keyData == (Keys.Control | Keys.O)) { OpenFileDialogToTab(); return true; }
            if (keyData == (Keys.Control | Keys.N)) { AddNewTab("untitled.luau", "", GetSelectedLanguage(), ""); return true; }
            if (keyData == (Keys.Control | Keys.F)) { ShowFindBar(false); return true; }
            if (keyData == (Keys.Control | Keys.H)) { ShowFindBar(true); return true; }
            if (keyData == Keys.Escape && findBar != null && findBar.Visible) { findBar.Visible = false; editorBox.Focus(); return true; }
            if (keyData == (Keys.Control | Keys.Shift | Keys.A)) { ToggleAiPanel(); return true; }
            if (keyData == Keys.F5) { RunCurrentInWsl(); return true; }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        // ==================== アイコン読込（小アイコン専用） ====================

        private void LoadAppIcon()
        {
            try
            {
                string iconPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "icon.png");
                if (!File.Exists(iconPath)) return;
                byte[] bytes = File.ReadAllBytes(iconPath);
                using (MemoryStream ms = new MemoryStream(bytes))
                using (Bitmap bmp = new Bitmap(ms))
                using (Bitmap smallBmp = new Bitmap(bmp, new Size(64, 64)))
                {
                    IntPtr hIcon = smallBmp.GetHicon();
                    this.Icon = (Icon)Icon.FromHandle(hIcon).Clone();
                    DestroyIcon(hIcon);
                }
            }
            catch { }
        }

        private Image LoadSmallTopIcon()
        {
            try
            {
                string iconPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "icon.png");
                if (!File.Exists(iconPath)) return null;
                byte[] bytes = File.ReadAllBytes(iconPath);
                using (MemoryStream ms = new MemoryStream(bytes))
                using (Bitmap bmp = new Bitmap(ms))
                {
                    Bitmap res = new Bitmap(20, 20);
                    using (Graphics g = Graphics.FromImage(res))
                    {
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.SmoothingMode = SmoothingMode.AntiAlias;
                        using (GraphicsPath gp = UiHelper.CreateRoundPath(new Rectangle(0, 0, 20, 20), 4))
                        {
                            g.SetClip(gp);
                            g.DrawImage(bmp, 0, 0, 20, 20);
                        }
                    }
                    return res;
                }
            }
            catch { return null; }
        }

        // ==================== フェード & 画面切替アニメ ====================

        private void StartFadeIn(double step)
        {
            if (fadeTimer != null)
            {
                fadeTimer.Stop();
                fadeTimer.Dispose();
                fadeTimer = null;
            }
            if (step >= 1.0)
            {
                this.Opacity = 1.0;
                return;
            }
            this.Opacity = 0.0;
            this.Update();

            fadeTimer = new System.Windows.Forms.Timer();
            fadeTimer.Interval = 16;
            fadeTimer.Tick += delegate
            {
                if (this.IsDisposed)
                {
                    if (fadeTimer != null) { fadeTimer.Stop(); fadeTimer.Dispose(); fadeTimer = null; }
                    return;
                }
                this.Opacity = Math.Min(1.0, this.Opacity + step);
                if (this.Opacity >= 1.0)
                {
                    fadeTimer.Stop();
                    fadeTimer.Dispose();
                    fadeTimer = null;
                }
            };
            fadeTimer.Start();
        }

        private void SwitchPage(Control targetPage, string sectionName)
        {
            if (targetPage == null) return;
            lblSection.Text = "• " + sectionName;

            btnNavHub.IsActive = (targetPage == hubPage);
            btnNavFav.IsActive = (targetPage == favPage);
            btnNavHome.IsActive = (targetPage == homePage);
            btnNavHub.Invalidate();
            btnNavFav.Invalidate();
            btnNavHome.Invalidate();

            if (targetPage == currentPage)
            {
                targetPage.Visible = true;
                targetPage.BringToFront();
                return;
            }

            if (targetPage == favPage) RefreshFavoritesPage();
            if (targetPage == homePage) SyncSettingsToUi();

            if (!appSettings.AnimEnabled || centerHost.Width <= 10 || centerHost.Height <= 10)
            {
                HideAllPages();
                targetPage.Bounds = centerHost.ClientRectangle;
                targetPage.Visible = true;
                targetPage.BringToFront();
                currentPage = targetPage;
                return;
            }

            StopTransition();

            Bitmap oldSnap = null;
            Bitmap newSnap = null;
            try
            {
                int w = centerHost.ClientSize.Width;
                int h = centerHost.ClientSize.Height;

                if (currentPage != null && currentPage.Visible)
                {
                    oldSnap = new Bitmap(w, h);
                    currentPage.DrawToBitmap(oldSnap, new Rectangle(0, 0, w, h));
                }

                targetPage.Bounds = centerHost.ClientRectangle;
                targetPage.Visible = true;
                targetPage.PerformLayout();
                targetPage.Update();

                newSnap = new Bitmap(w, h);
                targetPage.DrawToBitmap(newSnap, new Rectangle(0, 0, w, h));

                transOverlay = new TransitionOverlay();
                transOverlay.Bounds = centerHost.ClientRectangle;
                transOverlay.OldSnap = oldSnap;
                transOverlay.NewSnap = newSnap;
                transOverlay.Progress = 0f;
                transOverlay.SlidePixels = 14;
                centerHost.Controls.Add(transOverlay);
                transOverlay.BringToFront();

                Control prev = currentPage;
                currentPage = targetPage;
                if (prev != null && prev != targetPage) prev.Visible = false;
                targetPage.Visible = false;

                int frame = 0;
                int totalFrames = Math.Max(6, (int)(1.0 / appSettings.AnimStep) + 2);
                transTimer = new System.Windows.Forms.Timer();
                transTimer.Interval = 16;
                transTimer.Tick += delegate
                {
                    frame++;
                    float t = Math.Min(1f, (float)frame / totalFrames);
                    if (transOverlay != null && !transOverlay.IsDisposed)
                    {
                        transOverlay.Progress = t;
                        transOverlay.Invalidate();
                    }
                    if (t >= 1f)
                    {
                        targetPage.Bounds = centerHost.ClientRectangle;
                        targetPage.Visible = true;
                        targetPage.BringToFront();
                        StopTransition();
                    }
                };
                transTimer.Start();
            }
            catch
            {
                StopTransition();
                if (oldSnap != null) oldSnap.Dispose();
                if (newSnap != null) newSnap.Dispose();
                HideAllPages();
                targetPage.Bounds = centerHost.ClientRectangle;
                targetPage.Visible = true;
                targetPage.BringToFront();
                currentPage = targetPage;
            }
        }

        private void StopTransition()
        {
            if (transTimer != null)
            {
                transTimer.Stop();
                transTimer.Dispose();
                transTimer = null;
            }
            if (transOverlay != null)
            {
                if (transOverlay.OldSnap != null) { transOverlay.OldSnap.Dispose(); transOverlay.OldSnap = null; }
                if (transOverlay.NewSnap != null) { transOverlay.NewSnap.Dispose(); transOverlay.NewSnap = null; }
                if (transOverlay.Parent != null) transOverlay.Parent.Controls.Remove(transOverlay);
                transOverlay.Dispose();
                transOverlay = null;
            }
        }

        private void HideAllPages()
        {
            editorPage.Visible = false;
            homePage.Visible = false;
            hubPage.Visible = false;
            favPage.Visible = false;
        }

        // ==================== UI 構築 ====================

        private void BuildLayout()
        {
            // ---- Top Bar ----
            topBar = new Panel();
            topBar.Dock = DockStyle.Top;
            topBar.Height = 46;
            topBar.BackColor = Color.Transparent;
            topBar.Padding = new Padding(10, 8, 10, 6);
            topBar.MouseDown += DragWindow_MouseDown;
            topBar.DoubleClick += delegate { ToggleMaximize(); };

            btnBrandMenu = new RoundedButton();
            btnBrandMenu.Text = "  ArcStudio  v";
            btnBrandMenu.Size = new Size(146, 30);
            btnBrandMenu.Location = new Point(10, 8);
            btnBrandMenu.CornerRadius = 8;
            btnBrandMenu.NormalColor = Color.FromArgb(48, 56, 102);
            btnBrandMenu.HoverColor = Color.FromArgb(62, 74, 132);
            btnBrandMenu.PressColor = Color.FromArgb(38, 44, 82);
            btnBrandMenu.OutlineColor = Color.FromArgb(88, 100, 168);
            btnBrandMenu.TextPaddingLeft = 22;
            btnBrandMenu.Click += delegate
            {
                brandMenu.Show(btnBrandMenu, new Point(0, btnBrandMenu.Height + 4));
            };

            Image smallIcon = LoadSmallTopIcon();
            pbTopIcon = new PictureBox();
            pbTopIcon.Size = new Size(20, 20);
            pbTopIcon.Location = new Point(18, 13);
            pbTopIcon.BackColor = Color.FromArgb(48, 56, 102);
            pbTopIcon.SizeMode = PictureBoxSizeMode.Zoom;
            if (smallIcon != null)
            {
                pbTopIcon.Image = smallIcon;
            }
            else
            {
                pbTopIcon.Visible = false;
                btnBrandMenu.Text = "✦ ArcStudio  v";
                btnBrandMenu.TextPaddingLeft = 0;
            }
            pbTopIcon.Click += delegate { brandMenu.Show(btnBrandMenu, new Point(0, btnBrandMenu.Height + 4)); };

            lblSection = new Label();
            lblSection.Text = "• Editor";
            lblSection.ForeColor = UiTheme.TextMuted;
            lblSection.Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.2f, FontStyle.Regular);
            lblSection.AutoSize = true;
            lblSection.Location = new Point(168, 15);
            lblSection.MouseDown += DragWindow_MouseDown;

            BuildBrandMenu();

            Panel topRight = new Panel();
            topRight.Dock = DockStyle.Right;
            topRight.Width = 230;
            topRight.BackColor = Color.Transparent;
            topRight.MouseDown += DragWindow_MouseDown;

            btnToggleAi = new RoundedButton();
            btnToggleAi.Text = "✦ AI パネル";
            btnToggleAi.Size = new Size(106, 28);
            btnToggleAi.Location = new Point(8, 1);
            btnToggleAi.CornerRadius = 8;
            btnToggleAi.NormalColor = Color.FromArgb(72, 66, 148);
            btnToggleAi.HoverColor = Color.FromArgb(92, 84, 178);
            btnToggleAi.PressColor = Color.FromArgb(56, 52, 118);
            btnToggleAi.Click += delegate { ToggleAiPanel(); };

            btnMin = MakeCaptionBtn("─", 122);
            btnMin.Click += delegate
            {
                if (appSettings.AnimEnabled) this.Opacity = 0.0;
                this.WindowState = FormWindowState.Minimized;
            };

            btnMax = MakeCaptionBtn("□", 156);
            btnMax.Click += delegate { ToggleMaximize(); };

            btnClose = MakeCaptionBtn("×", 190);
            btnClose.HoverColor = Color.FromArgb(196, 62, 74);
            btnClose.Click += delegate { this.Close(); };

            topRight.Controls.Add(btnToggleAi);
            topRight.Controls.Add(btnMin);
            topRight.Controls.Add(btnMax);
            topRight.Controls.Add(btnClose);

            topBar.Controls.Add(pbTopIcon);
            topBar.Controls.Add(btnBrandMenu);
            topBar.Controls.Add(lblSection);
            topBar.Controls.Add(topRight);

            // ---- Status Bar ----
            statusBar = new Panel();
            statusBar.Dock = DockStyle.Bottom;
            statusBar.Height = 26;
            statusBar.BackColor = Color.FromArgb(14, 17, 28);
            statusBar.Padding = new Padding(12, 0, 12, 0);

            lblStatusLeft = new Label();
            lblStatusLeft.Dock = DockStyle.Left;
            lblStatusLeft.Width = 420;
            lblStatusLeft.TextAlign = ContentAlignment.MiddleLeft;
            lblStatusLeft.ForeColor = UiTheme.TextMuted;
            lblStatusLeft.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Regular);
            lblStatusLeft.Text = "main.luau  (0 chars)";

            lblStatusRight = new Label();
            lblStatusRight.Dock = DockStyle.Right;
            lblStatusRight.Width = 360;
            lblStatusRight.TextAlign = ContentAlignment.MiddleRight;
            lblStatusRight.ForeColor = UiTheme.TextMuted;
            lblStatusRight.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Regular);
            lblStatusRight.Text = "Ln 1, Col 1   |   Spaces: 4   |   UTF-8   |   Luau   |   v.2";

            statusBar.Controls.Add(lblStatusLeft);
            statusBar.Controls.Add(lblStatusRight);

            // ---- Body Host ----
            bodyHost = new Panel();
            bodyHost.Dock = DockStyle.Fill;
            bodyHost.BackColor = Color.Transparent;
            bodyHost.Padding = new Padding(10, 4, 10, 8);

            // Left Sidebar
            sideCard = new RoundedPanel();
            sideCard.Dock = DockStyle.Left;
            sideCard.Width = 216;
            sideCard.CornerRadius = 12;
            sideCard.Padding = new Padding(10);
            BuildSidebar();

            Panel gapLeft = new Panel();
            gapLeft.Dock = DockStyle.Left;
            gapLeft.Width = 8;
            gapLeft.BackColor = Color.Transparent;

            // Right AI Panel
            aiCard = new RoundedPanel();
            aiCard.Dock = DockStyle.Right;
            aiCard.Width = 310;
            aiCard.CornerRadius = 12;
            aiCard.Padding = new Padding(12);
            BuildAiPanel();

            Panel gapRight = new Panel();
            gapRight.Dock = DockStyle.Right;
            gapRight.Width = 8;
            gapRight.BackColor = Color.Transparent;

            // Center Host
            centerHost = new Panel();
            centerHost.Dock = DockStyle.Fill;
            centerHost.BackColor = Color.Transparent;
            centerHost.Resize += delegate
            {
                if (editorPage != null) editorPage.Bounds = centerHost.ClientRectangle;
                if (homePage != null) homePage.Bounds = centerHost.ClientRectangle;
                if (hubPage != null) hubPage.Bounds = centerHost.ClientRectangle;
                if (favPage != null) favPage.Bounds = centerHost.ClientRectangle;
            };

            BuildEditorPage();
            BuildHomeSettingsPage();
            BuildScriptHubPage();
            BuildFavoritesPage();

            centerHost.Controls.Add(editorPage);
            centerHost.Controls.Add(homePage);
            centerHost.Controls.Add(hubPage);
            centerHost.Controls.Add(favPage);

            HideAllPages();
            editorPage.Visible = true;
            currentPage = editorPage;

            bodyHost.Controls.Add(centerHost);
            bodyHost.Controls.Add(gapRight);
            bodyHost.Controls.Add(aiCard);
            bodyHost.Controls.Add(gapLeft);
            bodyHost.Controls.Add(sideCard);

            this.Controls.Add(bodyHost);
            this.Controls.Add(topBar);
            this.Controls.Add(statusBar);
        }

        private RoundedButton MakeCaptionBtn(string txt, int x)
        {
            RoundedButton b = new RoundedButton();
            b.Text = txt;
            b.Size = new Size(30, 26);
            b.Location = new Point(x, 2);
            b.CornerRadius = 6;
            b.NormalColor = Color.FromArgb(24, 29, 46);
            b.HoverColor = Color.FromArgb(46, 56, 86);
            b.PressColor = Color.FromArgb(18, 22, 36);
            b.Font = UiTheme.SafeFont("Segoe UI", 9.0f, FontStyle.Regular);
            return b;
        }

        private void BuildBrandMenu()
        {
            brandMenu = new ContextMenuStrip();
            brandMenu.BackColor = Color.FromArgb(22, 27, 44);
            brandMenu.ForeColor = UiTheme.TextPrimary;
            brandMenu.ShowImageMargin = false;

            brandMenu.Items.Add("ホーム/設定", null, delegate { SwitchPage(homePage, "Home / 設定"); });
            brandMenu.Items.Add("エディタ", null, delegate { SwitchPage(editorPage, "Editor"); });
            brandMenu.Items.Add("スクリプトハブ", null, delegate
            {
                SwitchPage(hubPage, "Script Hub");
                if (hubResultsFlow.Controls.Count == 0) FetchScriptBlox("");
            });
            brandMenu.Items.Add(new ToolStripSeparator());
            brandMenu.Items.Add("終了", null, delegate { this.Close(); });
        }

        private void BuildSidebar()
        {
            Panel header = new Panel();
            header.Dock = DockStyle.Top;
            header.Height = 32;
            header.BackColor = Color.Transparent;

            Label lblExp = new Label();
            lblExp.Text = "Explorer";
            lblExp.Font = UiTheme.SafeFont(UiTheme.UiFontName, 10f, FontStyle.Bold);
            lblExp.ForeColor = UiTheme.TextPrimary;
            lblExp.AutoSize = true;
            lblExp.Location = new Point(2, 5);

            RoundedButton btnOpenFolder = new RoundedButton();
            btnOpenFolder.Text = "📁";
            btnOpenFolder.Size = new Size(28, 24);
            btnOpenFolder.Location = new Point(132, 2);
            btnOpenFolder.CornerRadius = 6;
            btnOpenFolder.NormalColor = Color.FromArgb(32, 38, 60);
            btnOpenFolder.Click += delegate { PickExplorerFolder(); };

            RoundedButton btnNew = new RoundedButton();
            btnNew.Text = "+";
            btnNew.Size = new Size(28, 24);
            btnNew.Location = new Point(164, 2);
            btnNew.CornerRadius = 6;
            btnNew.NormalColor = Color.FromArgb(32, 38, 60);
            btnNew.Click += delegate { SwitchPage(editorPage, "Editor"); AddNewTab("untitled.luau", "", GetSelectedLanguage(), ""); };

            header.Controls.Add(lblExp);
            header.Controls.Add(btnOpenFolder);
            header.Controls.Add(btnNew);

            RoundedPanel searchWrap = new RoundedPanel();
            searchWrap.Dock = DockStyle.Top;
            searchWrap.Height = 30;
            searchWrap.CornerRadius = 7;
            searchWrap.FillColor = UiTheme.InputBg;
            searchWrap.BorderColor = UiTheme.BorderColor;
            searchWrap.Padding = new Padding(8, 5, 8, 4);

            sideSearchBox = new TextBox();
            sideSearchBox.Dock = DockStyle.Fill;
            sideSearchBox.BorderStyle = BorderStyle.None;
            sideSearchBox.BackColor = UiTheme.InputBg;
            sideSearchBox.ForeColor = UiTheme.TextPrimary;
            sideSearchBox.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.6f, FontStyle.Regular);
            sideSearchBox.TextChanged += delegate { RefreshSidebarList(); };
            searchWrap.Controls.Add(sideSearchBox);

            Panel sp1 = new Panel(); sp1.Dock = DockStyle.Top; sp1.Height = 8; sp1.BackColor = Color.Transparent;

            lblSavedCount = new Label();
            lblSavedCount.Dock = DockStyle.Top;
            lblSavedCount.Height = 22;
            lblSavedCount.Text = "★ SAVED (0)";
            lblSavedCount.ForeColor = UiTheme.TextMuted;
            lblSavedCount.Font = UiTheme.SafeFont(UiTheme.UiFontName, 7.8f, FontStyle.Bold);

            Panel quickPanel = new Panel();
            quickPanel.Dock = DockStyle.Bottom;
            quickPanel.Height = 122;
            quickPanel.BackColor = Color.Transparent;

            Label lblQuick = new Label();
            lblQuick.Text = "QUICK LINKS";
            lblQuick.ForeColor = UiTheme.TextMuted;
            lblQuick.Font = UiTheme.SafeFont(UiTheme.UiFontName, 7.5f, FontStyle.Bold);
            lblQuick.Location = new Point(2, 4);
            lblQuick.AutoSize = true;

            btnNavHub = MakeNavBtn("Script Hub", 24);
            btnNavHub.Click += delegate
            {
                SwitchPage(hubPage, "Script Hub");
                if (hubResultsFlow.Controls.Count == 0) FetchScriptBlox("");
            };

            btnNavFav = MakeNavBtn("★ Favorites", 57);
            btnNavFav.Click += delegate { SwitchPage(favPage, "Favorites"); };

            btnNavHome = MakeNavBtn("Home / 設定", 90);
            btnNavHome.Click += delegate { SwitchPage(homePage, "Home / 設定"); };

            quickPanel.Controls.Add(lblQuick);
            quickPanel.Controls.Add(btnNavHub);
            quickPanel.Controls.Add(btnNavFav);
            quickPanel.Controls.Add(btnNavHome);

            sideListPanel = new FlowLayoutPanel();
            sideListPanel.Dock = DockStyle.Fill;
            sideListPanel.FlowDirection = FlowDirection.TopDown;
            sideListPanel.WrapContents = false;
            sideListPanel.AutoScroll = true;
            sideListPanel.BackColor = Color.Transparent;

            sideCard.Controls.Add(sideListPanel);
            sideCard.Controls.Add(lblSavedCount);
            sideCard.Controls.Add(sp1);
            sideCard.Controls.Add(searchWrap);
            sideCard.Controls.Add(header);
            sideCard.Controls.Add(quickPanel);

            // 左下固定の Editor ボタン
            Panel sideBottomBar = new Panel();
            sideBottomBar.Dock = DockStyle.Bottom;
            sideBottomBar.Height = 40;
            sideBottomBar.Padding = new Padding(0, 6, 0, 0);
            sideBottomBar.BackColor = Color.Transparent;

            RoundedButton btnSideEditor = MakeToolBtn("Editor", UiTheme.AccentBlue, 180);
            btnSideEditor.Dock = DockStyle.Fill;
            btnSideEditor.Click += delegate { SwitchPage(editorPage, "Editor"); };

            sideBottomBar.Controls.Add(btnSideEditor);
            sideCard.Controls.Add(sideBottomBar);
        }

        private RoundedButton MakeNavBtn(string text, int y)
        {
            RoundedButton b = new RoundedButton();
            b.Text = text;
            b.Size = new Size(194, 28);
            b.Location = new Point(0, y);
            b.CornerRadius = 7;
            b.NormalColor = Color.FromArgb(26, 32, 50);
            b.HoverColor = Color.FromArgb(44, 54, 86);
            b.ActiveColor = Color.FromArgb(60, 72, 134);
            b.OutlineColor = Color.FromArgb(42, 50, 78);
            b.AlignFlags = TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine;
            b.TextPaddingLeft = 10;
            return b;
        }

        private void BuildAiPanel()
        {
            Panel aiHead = new Panel();
            aiHead.Dock = DockStyle.Top;
            aiHead.Height = 30;
            aiHead.BackColor = Color.Transparent;

            Label lblAiTitle = new Label();
            lblAiTitle.Text = "✦ Gemini Assistant";
            lblAiTitle.ForeColor = UiTheme.TextPrimary;
            lblAiTitle.Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.6f, FontStyle.Bold);
            lblAiTitle.AutoSize = true;
            lblAiTitle.Location = new Point(0, 5);

            lblTestBadge = new Label();
            lblTestBadge.Text = "TEST";
            lblTestBadge.ForeColor = Color.FromArgb(248, 204, 88);
            lblTestBadge.Font = UiTheme.SafeFont("Segoe UI", 7.8f, FontStyle.Bold);
            lblTestBadge.AutoSize = true;
            lblTestBadge.Location = new Point(150, 7);

            RoundedButton btnAiKey = new RoundedButton();
            btnAiKey.Text = "🔑";
            btnAiKey.Size = new Size(28, 24);
            btnAiKey.Location = new Point(226, 2);
            btnAiKey.CornerRadius = 6;
            btnAiKey.NormalColor = Color.FromArgb(34, 40, 64);
            btnAiKey.Click += delegate { SwitchPage(homePage, "Home / 設定"); if (txtSetApiKey != null) txtSetApiKey.Focus(); };

            RoundedButton btnAiClose = new RoundedButton();
            btnAiClose.Text = "×";
            btnAiClose.Size = new Size(26, 24);
            btnAiClose.Location = new Point(258, 2);
            btnAiClose.CornerRadius = 6;
            btnAiClose.NormalColor = Color.FromArgb(34, 40, 64);
            btnAiClose.Click += delegate { ToggleAiPanel(); };

            aiHead.Controls.Add(lblAiTitle);
            aiHead.Controls.Add(lblTestBadge);
            aiHead.Controls.Add(btnAiKey);
            aiHead.Controls.Add(btnAiClose);

            RoundedPanel modelWrap = new RoundedPanel();
            modelWrap.Dock = DockStyle.Top;
            modelWrap.Height = 30;
            modelWrap.CornerRadius = 7;
            modelWrap.FillColor = UiTheme.InputBg;
            modelWrap.BorderColor = UiTheme.BorderColor;
            modelWrap.Padding = new Padding(4, 3, 4, 3);

            cbAiModel = new DarkComboBox();
            cbAiModel.Dock = DockStyle.Fill;
            cbAiModel.Items.AddRange(modelIds);
            cbAiModel.SelectedIndexChanged += delegate
            {
                if (cbAiModel.SelectedItem != null)
                {
                    appSettings.DefaultModel = cbAiModel.SelectedItem.ToString();
                    UpdateUsageUi();
                }
            };
            modelWrap.Controls.Add(cbAiModel);

            Panel gap1 = new Panel(); gap1.Dock = DockStyle.Top; gap1.Height = 8; gap1.BackColor = Color.Transparent;

            RoundedPanel usageBox = new RoundedPanel();
            usageBox.Dock = DockStyle.Top;
            usageBox.Height = 68;
            usageBox.CornerRadius = 9;
            usageBox.FillColor = UiTheme.CardBgAlt;
            usageBox.BorderColor = UiTheme.BorderColor;
            usageBox.Padding = new Padding(10, 8, 10, 8);

            lblUsageDaily = new Label();
            lblUsageDaily.Text = "今日: 0回";
            lblUsageDaily.ForeColor = UiTheme.TextPrimary;
            lblUsageDaily.Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.0f, FontStyle.Bold);
            lblUsageDaily.Location = new Point(10, 8);
            lblUsageDaily.AutoSize = true;

            lblUsageRpm = new Label();
            lblUsageRpm.Text = "1分: 0/5";
            lblUsageRpm.ForeColor = UiTheme.TextMuted;
            lblUsageRpm.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Regular);
            lblUsageRpm.Location = new Point(136, 10);
            lblUsageRpm.AutoSize = true;

            rpmGauge = new RoundedGaugeBar();
            rpmGauge.Location = new Point(196, 14);
            rpmGauge.Size = new Size(78, 8);

            lblCountdown = new Label();
            lblCountdown.Text = "リセットまで --:--:--";
            lblCountdown.ForeColor = Color.FromArgb(108, 168, 255);
            lblCountdown.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Regular);
            lblCountdown.Location = new Point(10, 38);
            lblCountdown.AutoSize = true;

            RoundedButton btnCheckLimit = new RoundedButton();
            btnCheckLimit.Text = "上限確認";
            btnCheckLimit.Size = new Size(74, 24);
            btnCheckLimit.Location = new Point(200, 34);
            btnCheckLimit.CornerRadius = 6;
            btnCheckLimit.NormalColor = Color.FromArgb(40, 48, 76);
            btnCheckLimit.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Bold);
            btnCheckLimit.Click += delegate { ShowUsageDialog(); };

            usageBox.Controls.Add(lblUsageDaily);
            usageBox.Controls.Add(lblUsageRpm);
            usageBox.Controls.Add(rpmGauge);
            usageBox.Controls.Add(lblCountdown);
            usageBox.Controls.Add(btnCheckLimit);

            Panel gap2 = new Panel(); gap2.Dock = DockStyle.Top; gap2.Height = 8; gap2.BackColor = Color.Transparent;

            Panel aiBottom = new Panel();
            aiBottom.Dock = DockStyle.Bottom;
            aiBottom.Height = 104;
            aiBottom.BackColor = Color.Transparent;

            FlowLayoutPanel quickRow = new FlowLayoutPanel();
            quickRow.Dock = DockStyle.Top;
            quickRow.Height = 32;
            quickRow.WrapContents = false;
            quickRow.BackColor = Color.Transparent;
            quickRow.Padding = new Padding(0, 2, 0, 0);

            RoundedButton qbExplain = MakeQuickBtn("解剖", Color.FromArgb(62, 74, 134), 54, 5);
            qbExplain.Click += delegate { SendAiAction("explain"); };

            RoundedButton qbBug = MakeQuickBtn("バグ探し", Color.FromArgb(124, 68, 96), 72, 5);
            qbBug.Click += delegate { SendAiAction("bug"); };

            RoundedButton qbComment = MakeQuickBtn("コメント", Color.FromArgb(46, 108, 92), 72, 5);
            qbComment.Click += delegate { SendAiAction("comment"); };

            RoundedButton qbClear = MakeQuickBtn("消去", Color.FromArgb(46, 52, 74), 54, 0);
            qbClear.Click += delegate { aiChatBox.Clear(); };

            quickRow.Controls.Add(qbExplain);
            quickRow.Controls.Add(qbBug);
            quickRow.Controls.Add(qbComment);
            quickRow.Controls.Add(qbClear);

            Panel inputArea = new Panel();
            inputArea.Dock = DockStyle.Fill;
            inputArea.Padding = new Padding(0, 4, 0, 0);
            inputArea.BackColor = Color.Transparent;

            RoundedPanel aiInWrap = new RoundedPanel();
            aiInWrap.Dock = DockStyle.Fill;
            aiInWrap.CornerRadius = 9;
            aiInWrap.FillColor = UiTheme.InputBg;
            aiInWrap.BorderColor = UiTheme.BorderColor;
            aiInWrap.Padding = new Padding(8, 6, 8, 6);

            aiInputBox = new TextBox();
            aiInputBox.Dock = DockStyle.Fill;
            aiInputBox.Multiline = true;
            aiInputBox.BorderStyle = BorderStyle.None;
            aiInputBox.BackColor = UiTheme.InputBg;
            aiInputBox.ForeColor = UiTheme.TextPrimary;
            aiInputBox.Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.0f, FontStyle.Regular);
            aiInputBox.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter && !e.Shift)
                {
                    e.SuppressKeyPress = true;
                    SendAiPrompt(aiInputBox.Text.Trim());
                    aiInputBox.Clear();
                }
            };
            aiInWrap.Controls.Add(aiInputBox);

            Panel sendGap = new Panel(); sendGap.Dock = DockStyle.Right; sendGap.Width = 6; sendGap.BackColor = Color.Transparent;

            btnAiSend = new RoundedButton();
            btnAiSend.Text = "送信";
            btnAiSend.Dock = DockStyle.Right;
            btnAiSend.Width = 60;
            btnAiSend.CornerRadius = 9;
            btnAiSend.NormalColor = UiTheme.AccentBlue;
            btnAiSend.HoverColor = Color.FromArgb(88, 146, 255);
            btnAiSend.PressColor = Color.FromArgb(52, 102, 218);
            btnAiSend.Click += delegate
            {
                string prompt = aiInputBox.Text.Trim();
                if (!string.IsNullOrEmpty(prompt))
                {
                    aiInputBox.Clear();
                    SendAiPrompt(prompt);
                }
            };

            inputArea.Controls.Add(aiInWrap);
            inputArea.Controls.Add(sendGap);
            inputArea.Controls.Add(btnAiSend);

            aiBottom.Controls.Add(inputArea);
            aiBottom.Controls.Add(quickRow);

            RoundedPanel chatWrap = new RoundedPanel();
            chatWrap.Dock = DockStyle.Fill;
            chatWrap.CornerRadius = 9;
            chatWrap.FillColor = UiTheme.CardBgAlt;
            chatWrap.BorderColor = UiTheme.BorderColor;
            chatWrap.Padding = new Padding(8);

            aiChatBox = new RichTextBox();
            aiChatBox.Dock = DockStyle.Fill;
            aiChatBox.BorderStyle = BorderStyle.None;
            aiChatBox.ReadOnly = true;
            aiChatBox.BackColor = UiTheme.CardBgAlt;
            aiChatBox.ForeColor = UiTheme.TextPrimary;
            aiChatBox.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.8f, FontStyle.Regular);
            aiChatBox.ScrollBars = RichTextBoxScrollBars.Vertical;
            chatWrap.Controls.Add(aiChatBox);

            Panel gap3 = new Panel(); gap3.Dock = DockStyle.Bottom; gap3.Height = 6; gap3.BackColor = Color.Transparent;

            aiCard.Controls.Add(chatWrap);
            aiCard.Controls.Add(gap3);
            aiCard.Controls.Add(aiBottom);
            aiCard.Controls.Add(gap2);
            aiCard.Controls.Add(usageBox);
            aiCard.Controls.Add(gap1);
            aiCard.Controls.Add(modelWrap);
            aiCard.Controls.Add(aiHead);

            AppendAiMessage("ArcStudio AI", "ようこそ！右パネルではモデルごとのローカル使用回数・1分ペース・リセットまでのカウントダウンを表示するよ。\nAPI キー未入力のあいだは「TEST モード」でそのまま UI を試せるよ。\n「Home / 設定」または「🔑」ボタンから Gemini API キーを設定すると通信モードに切り替わるよ。", Color.FromArgb(128, 174, 255));
        }

        private RoundedButton MakeQuickBtn(string text, Color normalCol, int width, int rightMargin)
        {
            RoundedButton b = new RoundedButton();
            b.Text = text;
            b.Size = new Size(width, 26);
            b.Margin = new Padding(0, 0, rightMargin, 0);
            b.CornerRadius = 7;
            b.NormalColor = normalCol;
            b.HoverColor = ControlPaint.Light(normalCol, 0.25f);
            b.PressColor = ControlPaint.Dark(normalCol, 0.15f);
            b.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Bold);
            return b;
        }

        private void BuildEditorPage()
        {
            editorPage = new Panel();
            editorPage.Dock = DockStyle.Fill;
            editorPage.BackColor = Color.Transparent;

            RoundedPanel edCard = new RoundedPanel();
            edCard.Dock = DockStyle.Fill;
            edCard.CornerRadius = 12;
            edCard.Padding = new Padding(10);

            RoundedPanel tabBar = new RoundedPanel();
            tabBar.Dock = DockStyle.Top;
            tabBar.Height = 38;
            tabBar.CornerRadius = 8;
            tabBar.FillColor = UiTheme.CardBgAlt;
            tabBar.BorderColor = UiTheme.BorderColor;
            tabBar.Padding = new Padding(6, 5, 6, 4);

            tabStrip = new FlowLayoutPanel();
            tabStrip.Dock = DockStyle.Fill;
            tabStrip.WrapContents = false;
            tabStrip.AutoScroll = true;
            tabStrip.BackColor = Color.Transparent;
            tabBar.Controls.Add(tabStrip);

            Panel toolBar = new Panel();
            toolBar.Dock = DockStyle.Top;
            toolBar.Height = 40;
            toolBar.BackColor = Color.Transparent;

            FlowLayoutPanel toolsLeft = new FlowLayoutPanel();
            toolsLeft.Dock = DockStyle.Left;
            toolsLeft.Width = 536;
            toolsLeft.WrapContents = false;
            toolsLeft.BackColor = Color.Transparent;
            toolsLeft.Padding = new Padding(0, 7, 0, 0);

            RoundedButton btOpen = MakeToolBtn("開く", Color.FromArgb(40, 48, 72), 54);
            btOpen.Click += delegate { OpenFileDialogToTab(); };

            RoundedButton btSave = MakeToolBtn("保存", Color.FromArgb(40, 48, 72), 54);
            btSave.Click += delegate { SaveCurrentTab(); };

            RoundedButton btTpl = MakeToolBtn("テンプレ", Color.FromArgb(40, 48, 72), 74);
            btTpl.Click += delegate { InsertTemplate(); };

            RoundedButton btClr = MakeToolBtn("消去", Color.FromArgb(40, 48, 72), 54);
            btClr.Click += delegate { editorBox.Clear(); };

            RoundedButton btCopy = MakeToolBtn("コピー", Color.FromArgb(46, 58, 92), 64);
            btCopy.Click += delegate
            {
                if (!string.IsNullOrEmpty(editorBox.Text))
                {
                    Clipboard.SetText(editorBox.Text);
                    LogOutput("コードをクリップボードにコピーしました。");
                }
            };

            btnFavToggle = MakeToolBtn("★ Fav", UiTheme.AccentGold, 68);
            btnFavToggle.Click += delegate { SaveCurrentToFavorites(); };

            RoundedButton btColor = MakeToolBtn("色分け", Color.FromArgb(74, 68, 146), 64);
            btColor.Click += delegate { ApplySyntaxHighlighting(); RunProblemsCheck(); LogOutput("構文の色分けと問題チェックを更新しました。"); };

            RoundedButton btWsl = MakeToolBtn("▶ WSL", Color.FromArgb(46, 118, 92), 68);
            btWsl.Click += delegate { RunCurrentInWsl(); };

            toolsLeft.Controls.Add(btOpen);
            toolsLeft.Controls.Add(btSave);
            toolsLeft.Controls.Add(btTpl);
            toolsLeft.Controls.Add(btClr);
            toolsLeft.Controls.Add(btCopy);
            toolsLeft.Controls.Add(btnFavToggle);
            toolsLeft.Controls.Add(btColor);
            toolsLeft.Controls.Add(btWsl);

            Panel langRight = new Panel();
            langRight.Dock = DockStyle.Right;
            langRight.Width = 148;
            langRight.BackColor = Color.Transparent;

            Label lblLang = new Label();
            lblLang.Text = "言語";
            lblLang.ForeColor = UiTheme.TextMuted;
            lblLang.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.6f, FontStyle.Regular);
            lblLang.AutoSize = true;
            lblLang.Location = new Point(0, 12);

            RoundedPanel cbWrap = new RoundedPanel();
            cbWrap.Size = new Size(106, 26);
            cbWrap.Location = new Point(38, 7);
            cbWrap.CornerRadius = 6;
            cbWrap.FillColor = UiTheme.InputBg;
            cbWrap.BorderColor = UiTheme.BorderColor;
            cbWrap.Padding = new Padding(2);

            cbLang = new DarkComboBox();
            cbLang.Dock = DockStyle.Fill;
            cbLang.Items.AddRange(new object[] { "Luau", "C#", "C++", "Python", "Shell" });
            cbLang.SelectedIndex = 0;
            cbLang.SelectedIndexChanged += delegate
            {
                if (!isSwitchingTab && activeTabIndex >= 0 && activeTabIndex < openTabs.Count)
                {
                    openTabs[activeTabIndex].Language = GetSelectedLanguage();
                    ApplySyntaxHighlighting();
                    RunProblemsCheck();
                    UpdateStatusBar();
                }
            };
            cbWrap.Controls.Add(cbLang);

            langRight.Controls.Add(lblLang);
            langRight.Controls.Add(cbWrap);

            toolBar.Controls.Add(toolsLeft);
            toolBar.Controls.Add(langRight);

            RoundedPanel codeWrap = new RoundedPanel();
            codeWrap.Dock = DockStyle.Fill;
            codeWrap.CornerRadius = 9;
            codeWrap.FillColor = Color.FromArgb(14, 17, 29);
            codeWrap.BorderColor = UiTheme.BorderColor;
            codeWrap.Padding = new Padding(2);

            lineGutter = new LineNumberGutter();
            lineGutter.Dock = DockStyle.Left;

            editorBox = new RichTextBox();
            editorBox.Dock = DockStyle.Fill;
            editorBox.BorderStyle = BorderStyle.None;
            editorBox.BackColor = Color.FromArgb(14, 17, 29);
            editorBox.ForeColor = UiTheme.TextPrimary;
            editorBox.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, UiTheme.EditorFontSize, FontStyle.Regular);
            editorBox.AcceptsTab = true;
            editorBox.WordWrap = false;
            editorBox.ScrollBars = RichTextBoxScrollBars.Both;
            editorBox.DetectUrls = false;
            lineGutter.TargetEditor = editorBox;

            editorBox.TextChanged += delegate
            {
                if (isHighlighting || isSwitchingTab) return;
                if (activeTabIndex >= 0 && activeTabIndex < openTabs.Count)
                {
                    openTabs[activeTabIndex].Content = editorBox.Text;
                    if (!openTabs[activeTabIndex].IsDirty)
                    {
                        openTabs[activeTabIndex].IsDirty = true;
                        RebuildTabStrip();
                    }
                }
                UpdateStatusBar();
                lineGutter.Invalidate();
                if (highlightTimer != null) { highlightTimer.Stop(); highlightTimer.Start(); }
            };
            editorBox.SelectionChanged += delegate { UpdateStatusBar(); };
            editorBox.VScroll += delegate { lineGutter.Invalidate(); };
            editorBox.KeyDown += EditorBox_KeyDown;

            codeWrap.Controls.Add(editorBox);
            codeWrap.Controls.Add(lineGutter);

            findBar = new RoundedPanel();
            findBar.Dock = DockStyle.Top;
            findBar.Height = 36;
            findBar.CornerRadius = 7;
            findBar.FillColor = Color.FromArgb(24, 30, 48);
            findBar.BorderColor = UiTheme.BorderLight;
            findBar.Visible = false;

            Label lf = new Label { Text = "検索", ForeColor = UiTheme.TextMuted, Location = new Point(8, 10), AutoSize = true };
            txtFind = new TextBox { Location = new Point(40, 7), Width = 148, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary, BorderStyle = BorderStyle.FixedSingle };
            txtFind.TextChanged += delegate { UpdateFindCount(); };
            txtFind.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter)
                {
                    e.SuppressKeyPress = true;
                    FindTextStep(!e.Shift);
                }
            };

            RoundedButton btnPrev = MakeToolBtn("▲", Color.FromArgb(40, 48, 72), 30);
            btnPrev.Location = new Point(194, 5);
            btnPrev.Click += delegate { FindTextStep(false); };

            RoundedButton btnNext = MakeToolBtn("▼", Color.FromArgb(40, 48, 72), 30);
            btnNext.Location = new Point(228, 5);
            btnNext.Click += delegate { FindTextStep(true); };

            Label lr = new Label { Text = "置換", ForeColor = UiTheme.TextMuted, Location = new Point(266, 10), AutoSize = true };
            txtReplace = new TextBox { Location = new Point(298, 7), Width = 132, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary, BorderStyle = BorderStyle.FixedSingle };

            RoundedButton btnRepOne = MakeToolBtn("置換", UiTheme.AccentBlue, 46);
            btnRepOne.Location = new Point(436, 5);
            btnRepOne.Click += delegate { ReplaceCurrentMatch(); };

            RoundedButton btnRepAll = MakeToolBtn("全置換", Color.FromArgb(62, 74, 134), 56);
            btnRepAll.Location = new Point(486, 5);
            btnRepAll.Click += delegate { ReplaceAllMatches(); };

            lblFindCount = new Label { Text = "0件", ForeColor = UiTheme.TextMuted, Location = new Point(548, 10), AutoSize = true };

            RoundedButton btnFindClose = MakeToolBtn("×", Color.FromArgb(52, 46, 68), 26);
            btnFindClose.Location = new Point(604, 5);
            btnFindClose.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            btnFindClose.Click += delegate { findBar.Visible = false; editorBox.Focus(); };

            findBar.Controls.Add(lf);
            findBar.Controls.Add(txtFind);
            findBar.Controls.Add(btnPrev);
            findBar.Controls.Add(btnNext);
            findBar.Controls.Add(lr);
            findBar.Controls.Add(txtReplace);
            findBar.Controls.Add(btnRepOne);
            findBar.Controls.Add(btnRepAll);
            findBar.Controls.Add(lblFindCount);
            findBar.Controls.Add(btnFindClose);
            edCard.Controls.Add(codeWrap);
            edCard.Controls.Add(findBar);
            edCard.Controls.Add(toolBar);
            edCard.Controls.Add(tabBar);

            Panel gapBottom = new Panel();
            gapBottom.Dock = DockStyle.Bottom;
            gapBottom.Height = 8;
            gapBottom.BackColor = Color.Transparent;

            RoundedPanel bottomCard = new RoundedPanel();
            bottomCard.Dock = DockStyle.Bottom;
            bottomCard.Height = 172;
            bottomCard.CornerRadius = 12;
            bottomCard.Padding = new Padding(10, 6, 10, 8);

            Panel bTabs = new Panel();
            bTabs.Dock = DockStyle.Top;
            bTabs.Height = 30;
            bTabs.BackColor = Color.Transparent;

            btnTabOutput = MakeBottomTabBtn("Output 0", 0, 88);
            btnTabOutput.IsActive = true;
            btnTabOutput.Click += delegate { SelectBottomTab(0); };

            btnTabProblems = MakeBottomTabBtn("Problems 0", 92, 98);
            btnTabProblems.Click += delegate { SelectBottomTab(1); };

            btnTabTerminal = MakeBottomTabBtn("Terminal", 194, 86);
            btnTabTerminal.Click += delegate { SelectBottomTab(2); };

            RoundedButton btnClearBottom = new RoundedButton();
            btnClearBottom.Text = "Clear";
            btnClearBottom.Size = new Size(56, 24);
            btnClearBottom.Dock = DockStyle.Right;
            btnClearBottom.CornerRadius = 6;
            btnClearBottom.NormalColor = Color.FromArgb(34, 40, 64);
            btnClearBottom.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Bold);
            btnClearBottom.Click += delegate
            {
                if (activeBottomTab == 0) { outputBox.Clear(); outputCount = 0; UpdateBottomTabLabels(); }
                else if (activeBottomTab == 2) { terminalOut.Clear(); }
            };

            bTabs.Controls.Add(btnClearBottom);
            bTabs.Controls.Add(btnTabOutput);
            bTabs.Controls.Add(btnTabProblems);
            bTabs.Controls.Add(btnTabTerminal);

            Panel bBody = new Panel();
            bBody.Dock = DockStyle.Fill;
            bBody.BackColor = Color.FromArgb(14, 17, 29);

            outputBox = new RichTextBox();
            outputBox.Dock = DockStyle.Fill;
            outputBox.BorderStyle = BorderStyle.None;
            outputBox.ReadOnly = true;
            outputBox.BackColor = Color.FromArgb(14, 17, 29);
            outputBox.ForeColor = UiTheme.TextPrimary;
            outputBox.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, 9.2f, FontStyle.Regular);

            problemsList = new ListBox();
            problemsList.Dock = DockStyle.Fill;
            problemsList.BorderStyle = BorderStyle.None;
            problemsList.BackColor = Color.FromArgb(14, 17, 29);
            problemsList.ForeColor = Color.FromArgb(248, 198, 108);
            problemsList.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, 9.0f, FontStyle.Regular);
            problemsList.Visible = false;

            problemsList.DoubleClick += delegate
            {
                if (problemsList.SelectedItem == null) return;
                Match m = Regex.Match(problemsList.SelectedItem.ToString(), @"Ln\s+(\d+)");
                if (m.Success)
                {
                    int ln = int.Parse(m.Groups[1].Value) - 1;
                    if (ln >= 0 && ln < editorBox.Lines.Length)
                    {
                        int charIdx = editorBox.GetFirstCharIndexFromLine(ln);
                        if (charIdx >= 0)
                        {
                            editorBox.Select(charIdx, 0);
                            editorBox.ScrollToCaret();
                            editorBox.Focus();
                        }
                    }
                }
            };

            terminalPanel = new Panel();
            terminalPanel.Dock = DockStyle.Fill;
            terminalPanel.BackColor = Color.FromArgb(14, 17, 29);
            terminalPanel.Visible = false;

            terminalOut = new RichTextBox();
            terminalOut.Dock = DockStyle.Fill;
            terminalOut.BorderStyle = BorderStyle.None;
            terminalOut.ReadOnly = true;
            terminalOut.BackColor = Color.FromArgb(12, 14, 24);
            terminalOut.ForeColor = Color.FromArgb(164, 224, 178);
            terminalOut.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, 9.0f, FontStyle.Regular);
            terminalOut.Text = "ArcStudio Terminal (コマンドを入力して Enter)\n";

            Panel termInBar = new Panel();
            termInBar.Dock = DockStyle.Bottom;
            termInBar.Height = 26;
            termInBar.BackColor = Color.FromArgb(22, 26, 42);
            termInBar.Padding = new Padding(6, 4, 6, 3);

            Label lblPrompt = new Label();
            lblPrompt.Text = ">";
            lblPrompt.Dock = DockStyle.Left;
            lblPrompt.Width = 14;
            lblPrompt.ForeColor = Color.FromArgb(108, 184, 255);
            lblPrompt.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, 9.0f, FontStyle.Bold);

            terminalInput = new TextBox();
            terminalInput.Dock = DockStyle.Fill;
            terminalInput.BorderStyle = BorderStyle.None;
            terminalInput.BackColor = Color.FromArgb(22, 26, 42);
            terminalInput.ForeColor = UiTheme.TextPrimary;
            terminalInput.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, 9.0f, FontStyle.Regular);
            terminalInput.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter)
                {
                    e.SuppressKeyPress = true;
                    string cmd = terminalInput.Text.Trim();
                    terminalInput.Clear();
                    if (!string.IsNullOrEmpty(cmd)) RunTerminalCommand(cmd);
                }
            };
            termInBar.Controls.Add(terminalInput);
            termInBar.Controls.Add(lblPrompt);

            terminalPanel.Controls.Add(terminalOut);
            terminalPanel.Controls.Add(termInBar);

            bBody.Controls.Add(outputBox);
            bBody.Controls.Add(problemsList);
            bBody.Controls.Add(terminalPanel);

            bottomCard.Controls.Add(bBody);
            bottomCard.Controls.Add(bTabs);

            editorPage.Controls.Add(edCard);
            editorPage.Controls.Add(gapBottom);
            editorPage.Controls.Add(bottomCard);
        }

        private RoundedButton MakeToolBtn(string text, Color bg, int w)
        {
            RoundedButton b = new RoundedButton();
            b.Text = text;
            b.Size = new Size(w, 26);
            b.Margin = new Padding(0, 0, 5, 0);
            b.CornerRadius = 7;
            b.NormalColor = bg;
            b.HoverColor = ControlPaint.Light(bg, 0.25f);
            b.PressColor = ControlPaint.Dark(bg, 0.15f);
            b.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.3f, FontStyle.Bold);
            return b;
        }

        private RoundedButton MakeBottomTabBtn(string text, int x, int w)
        {
            RoundedButton b = new RoundedButton();
            b.Text = text;
            b.Size = new Size(w, 24);
            b.Location = new Point(x, 2);
            b.CornerRadius = 6;
            b.NormalColor = Color.FromArgb(24, 29, 46);
            b.HoverColor = Color.FromArgb(40, 48, 76);
            b.ActiveColor = Color.FromArgb(56, 68, 122);
            b.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Bold);
            return b;
        }
// ==================== Home / 設定ページ ====================

        private void BuildHomeSettingsPage()
        {
            homePage = new Panel();
            homePage.Dock = DockStyle.Fill;
            homePage.BackColor = Color.Transparent;

            RoundedPanel homeOuter = new RoundedPanel();
            homeOuter.Dock = DockStyle.Fill;
            homeOuter.CornerRadius = 12;
            homeOuter.Padding = new Padding(16);

            Panel scrollHost = new Panel();
            scrollHost.Dock = DockStyle.Fill;
            scrollHost.AutoScroll = true;
            scrollHost.BackColor = Color.Transparent;

            int y = 6;
            int cardW = 630;

// 1. Welcome Card
            RoundedPanel cWelcome = MakeSettingsCard(cardW, 100, ref y);
            Label lw1 = new Label
            {
                Text = "ArcStudio v" + AppVersion + " — Home & 設定",
                ForeColor = UiTheme.TextPrimary,
                Font = UiTheme.SafeFont(UiTheme.UiFontName, 14f, FontStyle.Bold),
                Location = new Point(16, 14),
                AutoSize = true
            };
            Label lw2 = new Label
            {
                Text = "現在のバージョン: v" + AppVersion + "（フォント・背景・アニメーション・Gemini AI・データ管理）",
                ForeColor = UiTheme.TextMuted,
                Font = UiTheme.SafeFont(UiTheme.UiFontName, 9f, FontStyle.Regular),
                Location = new Point(18, 44),
                AutoSize = true
            };

            RoundedButton btnBackEd = MakeToolBtn("Editor に戻る", UiTheme.AccentBlue, 112);
            btnBackEd.Location = new Point(18, 68);
            btnBackEd.Click += delegate { SwitchPage(editorPage, "Editor"); };

            RoundedButton btnQuickNew = MakeToolBtn("新規ファイル", Color.FromArgb(46, 56, 86), 104);
            btnQuickNew.Location = new Point(138, 68);
            btnQuickNew.Click += delegate { SwitchPage(editorPage, "Editor"); AddNewTab("untitled.luau", "", GetSelectedLanguage(), ""); };

            cWelcome.Controls.Add(lw1);
            cWelcome.Controls.Add(lw2);
            cWelcome.Controls.Add(btnBackEd);
            cWelcome.Controls.Add(btnQuickNew);
            scrollHost.Controls.Add(cWelcome);

            // 1.5. 更新内容 (What's New in v2.1)
            RoundedPanel cChangelog = MakeSettingsCard(cardW, 134, ref y);
            cChangelog.Controls.Add(MakeCardTitle("更新内容（v" + AppVersion + "）"));
            Label lLog = new Label
            {
                Text =
                    "・【WSL 実行】.py / .sh / .c / .cpp ファイルを WSL で直接コンパイル・実行\n" +
                    "・【左下ナビ】サイドバー左下に「Editor」クイック切替ボタンを追加\n" +
                    "・【Home ページ】現在のバージョン表示と更新内容カードを追加\n" +
                    "・【UI改善】読みにくかった「雛形」ボタンを「テンプレ」に変更",
                ForeColor = UiTheme.TextPrimary,
                Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.8f, FontStyle.Regular),
                Location = new Point(18, 40),
                Size = new Size(cardW - 36, 84)
            };
            cChangelog.Controls.Add(lLog);
            scrollHost.Controls.Add(cChangelog);

            // 2. Font & Background Card
            RoundedPanel cAppear = MakeSettingsCard(cardW, 212, ref y);
            cAppear.Controls.Add(MakeCardTitle("外観・フォント・背景画像"));

            List<string> allFonts = new List<string>();
            List<string> monoFonts = new List<string>();
            using (InstalledFontCollection ifc = new InstalledFontCollection())
            {
                foreach (FontFamily ff in ifc.Families)
                {
                    allFonts.Add(ff.Name);
                    string low = ff.Name.ToLowerInvariant();
                    if (low.Contains("mono") || low.Contains("consolas") || low.Contains("courier") || low.Contains("hack") || low.Contains("plemol") || low.Contains("fira") || low.Contains("source code") || low.Contains("jetbrains") || low.Contains("ms gothic") || low.Contains("biz udgothic"))
                    {
                        monoFonts.Add(ff.Name);
                    }
                }
            }
            allFonts.Sort();
            monoFonts.Sort();
            List<string> edFontList = new List<string>();
            edFontList.AddRange(monoFonts);
            foreach (string fn in allFonts)
            {
                if (!edFontList.Contains(fn)) edFontList.Add(fn);
            }

            cAppear.Controls.Add(MakeFieldLabel("UI フォント", 44));
            cbSetUiFont = new DarkComboBox { Location = new Point(160, 40), Width = 240 };
            cbSetUiFont.Items.AddRange(allFonts.ToArray());
            numSetUiSize = new NumericUpDown { Location = new Point(414, 41), Width = 62, Minimum = 8, Maximum = 16, DecimalPlaces = 1, Increment = 0.5m, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary };
            cAppear.Controls.Add(cbSetUiFont);
            cAppear.Controls.Add(numSetUiSize);

            cAppear.Controls.Add(MakeFieldLabel("エディタ フォント", 80));
            cbSetEdFont = new DarkComboBox { Location = new Point(160, 76), Width = 240 };
            cbSetEdFont.Items.AddRange(edFontList.ToArray());
            numSetEdSize = new NumericUpDown { Location = new Point(414, 77), Width = 62, Minimum = 8, Maximum = 26, DecimalPlaces = 1, Increment = 0.5m, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary };
            cAppear.Controls.Add(cbSetEdFont);
            cAppear.Controls.Add(numSetEdSize);

            cAppear.Controls.Add(MakeFieldLabel("背景画像", 118));
            RoundedButton btnPickBg = MakeToolBtn("画像を選択", Color.FromArgb(50, 62, 102), 102);
            btnPickBg.Location = new Point(160, 114);
            btnPickBg.Click += delegate
            {
                using (OpenFileDialog ofd = new OpenFileDialog { Filter = "画像ファイル|*.png;*.jpg;*.jpeg;*.bmp" })
                {
                    if (ofd.ShowDialog() == DialogResult.OK)
                    {
                        appSettings.BgImagePath = ofd.FileName;
                        lblSetBgFile.Text = Path.GetFileName(ofd.FileName);
                        ApplyAllSettingsLive();
                    }
                }
            };
            RoundedButton btnClearBg = MakeToolBtn("クリア", Color.FromArgb(56, 48, 72), 68);
            btnClearBg.Location = new Point(268, 114);
            btnClearBg.Click += delegate
            {
                appSettings.BgImagePath = "";
                lblSetBgFile.Text = "(なし)";
                ApplyAllSettingsLive();
            };
            lblSetBgFile = new Label { Text = "(なし)", ForeColor = UiTheme.TextMuted, Location = new Point(346, 120), Width = 260, AutoEllipsis = true };
            cAppear.Controls.Add(btnPickBg);
            cAppear.Controls.Add(btnClearBg);
            cAppear.Controls.Add(lblSetBgFile);

            cAppear.Controls.Add(MakeFieldLabel("背景の不透明度", 160));
            tbSetBgOpacity = new TrackBar { Location = new Point(156, 152), Width = 250, Minimum = 0, Maximum = 100, TickFrequency = 10, BackColor = UiTheme.CardBgAlt };
            lblSetBgOpacityVal = new Label { Text = "30%", ForeColor = UiTheme.TextPrimary, Location = new Point(416, 160), AutoSize = true };
            tbSetBgOpacity.Scroll += delegate
            {
                lblSetBgOpacityVal.Text = tbSetBgOpacity.Value.ToString() + "%";
                appSettings.BgOpacity = tbSetBgOpacity.Value;
                ApplyAllSettingsLive();
            };
            cAppear.Controls.Add(tbSetBgOpacity);
            cAppear.Controls.Add(lblSetBgOpacityVal);
            scrollHost.Controls.Add(cAppear);

            // 3. Animation Card
            RoundedPanel cAnim = MakeSettingsCard(cardW, 92, ref y);
            cAnim.Controls.Add(MakeCardTitle("アニメーション設定"));
            chkSetAnim = new CheckBox { Text = "ぬるっとフェードを有効にする（起動・復帰・画面切替）", ForeColor = UiTheme.TextPrimary, Location = new Point(18, 46), AutoSize = true, Checked = true };
            cbSetAnimSpeed = new DarkComboBox { Location = new Point(400, 44), Width = 110 };
            cbSetAnimSpeed.Items.AddRange(new object[] { "ゆっくり", "普通", "速い" });
            cAnim.Controls.Add(chkSetAnim);
            cAnim.Controls.Add(cbSetAnimSpeed);
            scrollHost.Controls.Add(cAnim);

            // 4. Gemini AI Card
            RoundedPanel cAi = MakeSettingsCard(cardW, 174, ref y);
            cAi.Controls.Add(MakeCardTitle("Gemini AI 設定"));

            cAi.Controls.Add(MakeFieldLabel("Gemini API キー", 46));
            txtSetApiKey = new TextBox { Location = new Point(160, 44), Width = 278, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary, BorderStyle = BorderStyle.FixedSingle, UseSystemPasswordChar = true };
            chkShowApiKey = new CheckBox { Text = "表示", ForeColor = UiTheme.TextMuted, Location = new Point(448, 45), AutoSize = true };
            chkShowApiKey.CheckedChanged += delegate { txtSetApiKey.UseSystemPasswordChar = !chkShowApiKey.Checked; };
            RoundedButton btnDelKey = MakeToolBtn("削除", UiTheme.AccentRose, 58);
            btnDelKey.Location = new Point(514, 42);
            btnDelKey.Click += delegate
            {
                txtSetApiKey.Text = "";
                appSettings.ApiKey = "";
                AppDataStore.SaveSettings(appSettings);
                UpdateUsageUi();
                LogOutput("API キーを削除しました（TEST モードに戻りました）。");
            };
            cAi.Controls.Add(txtSetApiKey);
            cAi.Controls.Add(chkShowApiKey);
            cAi.Controls.Add(btnDelKey);

            cAi.Controls.Add(MakeFieldLabel("デフォルトモデル", 86));
            cbSetDefModel = new DarkComboBox { Location = new Point(160, 82), Width = 240 };
            cbSetDefModel.Items.AddRange(modelIds);
            cAi.Controls.Add(cbSetDefModel);

            cAi.Controls.Add(MakeFieldLabel("AI 応答スタイル", 126));
            cbSetAiStyle = new DarkComboBox { Location = new Point(160, 122), Width = 240 };
            cbSetAiStyle.Items.AddRange(aiStyleItems);
            cAi.Controls.Add(cbSetAiStyle);
            scrollHost.Controls.Add(cAi);

            // 5. Save & Data Management Card
            RoundedPanel cData = MakeSettingsCard(cardW, 92, ref y);
            cData.Controls.Add(MakeCardTitle("保存 & データ管理"));

            RoundedButton btnSaveAll = MakeToolBtn("適用して保存", UiTheme.AccentBlue, 130);
            btnSaveAll.Height = 32;
            btnSaveAll.Location = new Point(18, 42);
            btnSaveAll.Click += delegate { SaveSettingsFromUi(); };

            RoundedButton btnOpenDir = MakeToolBtn("保存フォルダを開く", Color.FromArgb(46, 58, 92), 146);
            btnOpenDir.Height = 32;
            btnOpenDir.Location = new Point(160, 42);
            btnOpenDir.Click += delegate { OpenDataFolder(); };

            RoundedButton btnReset = MakeToolBtn("設定を初期値に戻す", UiTheme.AccentRose, 152);
            btnReset.Height = 32;
            btnReset.Location = new Point(318, 42);
            btnReset.Click += delegate { ResetSettingsPrompt(); };

            RoundedButton btnUpdate = MakeToolBtn("アップデート確認", Color.FromArgb(46, 118, 92), 132);
            btnUpdate.Height = 32;
            btnUpdate.Location = new Point(482, 42);
            btnUpdate.Click += delegate { CheckForUpdates(); };

            cData.Controls.Add(btnSaveAll);
            cData.Controls.Add(btnOpenDir);
            cData.Controls.Add(btnReset);
            cData.Controls.Add(btnUpdate);
            scrollHost.Controls.Add(cData);

            homeOuter.Controls.Add(scrollHost);
            homePage.Controls.Add(homeOuter);
        }

        private RoundedPanel MakeSettingsCard(int w, int h, ref int y)
        {
            RoundedPanel p = new RoundedPanel();
            p.Size = new Size(w, h);
            p.Location = new Point(4, y);
            p.CornerRadius = 10;
            p.FillColor = UiTheme.CardBgAlt;
            p.BorderColor = UiTheme.BorderColor;
            y += h + 12;
            return p;
        }

        private Label MakeCardTitle(string text)
        {
            Label l = new Label();
            l.Text = text;
            l.ForeColor = Color.FromArgb(148, 178, 255);
            l.Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.6f, FontStyle.Bold);
            l.Location = new Point(16, 12);
            l.AutoSize = true;
            return l;
        }

        private Label MakeFieldLabel(string text, int y)
        {
            Label l = new Label();
            l.Text = text;
            l.ForeColor = UiTheme.TextPrimary;
            l.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.9f, FontStyle.Regular);
            l.Location = new Point(18, y);
            l.AutoSize = true;
            return l;
        }

        // ==================== Script Hub ページ (ScriptBlox) ====================

        private void BuildScriptHubPage()
        {
            hubPage = new Panel();
            hubPage.Dock = DockStyle.Fill;
            hubPage.BackColor = Color.Transparent;

            RoundedPanel hubCard = new RoundedPanel();
            hubCard.Dock = DockStyle.Fill;
            hubCard.CornerRadius = 12;
            hubCard.Padding = new Padding(14);

            Panel hubTop = new Panel();
            hubTop.Dock = DockStyle.Top;
            hubTop.Height = 68;
            hubTop.BackColor = Color.Transparent;

            Label lhTitle = new Label { Text = "Script Hub (ScriptBlox)", ForeColor = UiTheme.TextPrimary, Font = UiTheme.SafeFont(UiTheme.UiFontName, 12.5f, FontStyle.Bold), Location = new Point(0, 0), AutoSize = true };

            RoundedPanel hsWrap = new RoundedPanel { Location = new Point(0, 32), Size = new Size(340, 28), CornerRadius = 7, FillColor = UiTheme.InputBg, BorderColor = UiTheme.BorderColor, Padding = new Padding(8, 5, 8, 4) };
            hubSearchBox = new TextBox { Dock = DockStyle.Fill, BorderStyle = BorderStyle.None, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary };
            hubSearchBox.KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; FetchScriptBlox(hubSearchBox.Text.Trim()); }
            };
            hsWrap.Controls.Add(hubSearchBox);

            RoundedButton btnHubSearch = MakeToolBtn("検索", UiTheme.AccentBlue, 68);
            btnHubSearch.Location = new Point(348, 33);
            btnHubSearch.Click += delegate { FetchScriptBlox(hubSearchBox.Text.Trim()); };

            RoundedButton btnHubLatest = MakeToolBtn("最新を取得", Color.FromArgb(46, 58, 92), 92);
            btnHubLatest.Location = new Point(422, 33);
            btnHubLatest.Click += delegate { hubSearchBox.Clear(); FetchScriptBlox(""); };

            lblHubStatus = new Label { Text = "", ForeColor = UiTheme.TextMuted, Location = new Point(522, 39), AutoSize = true };

            hubTop.Controls.Add(lhTitle);
            hubTop.Controls.Add(hsWrap);
            hubTop.Controls.Add(btnHubSearch);
            hubTop.Controls.Add(btnHubLatest);
            hubTop.Controls.Add(lblHubStatus);

            hubResultsFlow = new FlowLayoutPanel();
            hubResultsFlow.Dock = DockStyle.Fill;
            hubResultsFlow.AutoScroll = true;
            hubResultsFlow.WrapContents = true;
            hubResultsFlow.BackColor = Color.Transparent;

            hubCard.Controls.Add(hubResultsFlow);
            hubCard.Controls.Add(hubTop);
            hubPage.Controls.Add(hubCard);
        }

        // ==================== Favorites ページ ====================

        private void BuildFavoritesPage()
        {
            favPage = new Panel();
            favPage.Dock = DockStyle.Fill;
            favPage.BackColor = Color.Transparent;

            RoundedPanel favCard = new RoundedPanel();
            favCard.Dock = DockStyle.Fill;
            favCard.CornerRadius = 12;
            favCard.Padding = new Padding(14);

            Panel favTop = new Panel();
            favTop.Dock = DockStyle.Top;
            favTop.Height = 40;
            favTop.BackColor = Color.Transparent;

            Label lfTitle = new Label { Text = "★ Favorites（保存スクリプト）", ForeColor = UiTheme.TextPrimary, Font = UiTheme.SafeFont(UiTheme.UiFontName, 12.5f, FontStyle.Bold), Location = new Point(0, 4), AutoSize = true };
            RoundedButton btnFavOpenDir = MakeToolBtn("保存フォルダ", Color.FromArgb(46, 58, 92), 104);
            btnFavOpenDir.Dock = DockStyle.Right;
            btnFavOpenDir.Click += delegate { OpenDataFolder(); };

            favTop.Controls.Add(lfTitle);
            favTop.Controls.Add(btnFavOpenDir);

            favListFlow = new FlowLayoutPanel();
            favListFlow.Dock = DockStyle.Fill;
            favListFlow.AutoScroll = true;
            favListFlow.FlowDirection = FlowDirection.TopDown;
            favListFlow.WrapContents = false;
            favListFlow.BackColor = Color.Transparent;

            favCard.Controls.Add(favListFlow);
            favCard.Controls.Add(favTop);
            favPage.Controls.Add(favCard);
        }

        // ==================== タブ & セッション管理 ====================

        private void InitSessionTabs()
        {
            SessionData ses = AppDataStore.LoadSession();
            if (ses != null && ses.Tabs.Count > 0)
            {
                openTabs = ses.Tabs;
                activeTabIndex = Math.Max(0, Math.Min(ses.ActiveIndex, openTabs.Count - 1));
            }
            else
            {
                openTabs.Clear();
                openTabs.Add(new TabState
                {
                    Title = "main.luau",
                    FilePath = "",
                    Language = "Luau",
                    Content = "-- ArcStudio v2.1 (Luau)\r\nlocal message = \"Hello from Luau!\"\r\n\r\nlocal function greet(name)\r\n    print(message, name)\r\nend\r\n\r\ngreet(\"Creator\")\r\n",
                    CursorPos = 0
                });
                activeTabIndex = 0;
            }
            RebuildTabStrip();
            LoadTabIntoEditor(activeTabIndex);
        }

        private void AddNewTab(string title, string filePath, string lang, string content)
        {
            SaveEditorIntoCurrentTab();
            openTabs.Add(new TabState { Title = title, FilePath = filePath, Language = lang, Content = content, CursorPos = 0 });
            activeTabIndex = openTabs.Count - 1;
            RebuildTabStrip();
            LoadTabIntoEditor(activeTabIndex);
            SaveSessionNow();
        }

        private void CloseTab(int idx)
        {
            if (idx < 0 || idx >= openTabs.Count) return;
            SaveEditorIntoCurrentTab();
            TabState target = openTabs[idx];

            if (target.IsDirty)
            {
                DialogResult dr = MessageBox.Show(
                    "「" + target.Title + "」には保存していない変更があります。\n保存しますか？",
                    "未保存の変更",
                    MessageBoxButtons.YesNoCancel,
                    MessageBoxIcon.Question);
                if (dr == DialogResult.Cancel) return;
                if (dr == DialogResult.Yes)
                {
                    if (!SaveTabByIndex(idx)) return;
                }
            }

            if (openTabs.Count <= 1)
            {
                openTabs[0].Content = "";
                openTabs[0].FilePath = "";
                openTabs[0].Title = "untitled.luau";
                openTabs[0].IsDirty = false;
                LoadTabIntoEditor(0);
                RebuildTabStrip();
                SaveSessionNow();
                return;
            }
            openTabs.RemoveAt(idx);
            if (activeTabIndex >= openTabs.Count) activeTabIndex = openTabs.Count - 1;
            RebuildTabStrip();
            LoadTabIntoEditor(activeTabIndex);
            SaveSessionNow();
        }

        private bool SaveTabByIndex(int idx)
        {
            if (idx < 0 || idx >= openTabs.Count) return false;
            TabState t = openTabs[idx];
            if (string.IsNullOrEmpty(t.FilePath))
            {
                using (SaveFileDialog sfd = new SaveFileDialog { FileName = t.Title, Filter = "コードファイル|*.luau;*.lua;*.py;*.sh;*.cs;*.cpp;*.h;*.c;*.txt|すべてのファイル|*.*" })
                {
                    if (sfd.ShowDialog() != DialogResult.OK) return false;
                    t.FilePath = sfd.FileName;
                    t.Title = Path.GetFileName(sfd.FileName);
                }
            }
            try
            {
                File.WriteAllText(t.FilePath, t.Content ?? "", new UTF8Encoding(true));
                t.IsDirty = false;
                RebuildTabStrip();
                UpdateStatusBar();
                LogOutput("保存しました: " + t.FilePath);
                return true;
            }
            catch (Exception ex)
            {
                LogOutput("保存失敗: " + ex.Message);
                return false;
            }
        }

        private void RebuildTabStrip()
        {
            tabStrip.SuspendLayout();
            tabStrip.Controls.Clear();

            for (int i = 0; i < openTabs.Count; i++)
            {
                int capIdx = i;
                TabState t = openTabs[i];
                bool isSel = (i == activeTabIndex);

                RoundedPanel pill = new RoundedPanel();
                pill.Size = new Size(138, 26);
                pill.Margin = new Padding(0, 0, 5, 0);
                pill.CornerRadius = 6;
                pill.FillColor = isSel ? Color.FromArgb(46, 56, 98) : Color.FromArgb(24, 29, 46);
                pill.BorderColor = isSel ? Color.FromArgb(100, 118, 200) : Color.FromArgb(38, 46, 70);

                Label lblName = new Label();
                lblName.Text = (t.IsDirty ? "● " : "") + t.Title;
                lblName.ForeColor = isSel ? UiTheme.TextPrimary : UiTheme.TextMuted;
                lblName.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, isSel ? FontStyle.Bold : FontStyle.Regular);
                lblName.Location = new Point(8, 5);
                lblName.Size = new Size(104, 16);
                lblName.AutoEllipsis = true;
                lblName.Cursor = Cursors.Hand;
                lblName.Click += delegate
                {
                    if (activeTabIndex == capIdx) return;
                    SaveEditorIntoCurrentTab();
                    activeTabIndex = capIdx;
                    RebuildTabStrip();
                    LoadTabIntoEditor(activeTabIndex);
                };

                lblName.DoubleClick += delegate
                {
                    using (Form dlg = new Form())
                    {
                        dlg.Text = "タブ名を変更";
                        dlg.Size = new Size(300, 134);
                        dlg.StartPosition = FormStartPosition.CenterParent;
                        dlg.FormBorderStyle = FormBorderStyle.FixedDialog;
                        dlg.MaximizeBox = false;
                        dlg.MinimizeBox = false;
                        dlg.BackColor = UiTheme.CardBg;

                        TextBox tb = new TextBox { Text = t.Title, Location = new Point(14, 16), Width = 256, BackColor = UiTheme.InputBg, ForeColor = UiTheme.TextPrimary, BorderStyle = BorderStyle.FixedSingle };
                        Button ok = new Button { Text = "変更", DialogResult = DialogResult.OK, Location = new Point(180, 52), Width = 90, BackColor = UiTheme.AccentBlue, ForeColor = Color.White, FlatStyle = FlatStyle.Flat };
                        dlg.Controls.Add(tb);
                        dlg.Controls.Add(ok);
                        dlg.AcceptButton = ok;

                        if (dlg.ShowDialog(this) == DialogResult.OK && !string.IsNullOrWhiteSpace(tb.Text))
                        {
                            t.Title = tb.Text.Trim();
                            RebuildTabStrip();
                            UpdateStatusBar();
                            SaveSessionNow();
                        }
                    }
                };

                Label lblX = new Label();
                lblX.Text = "×";
                lblX.ForeColor = UiTheme.TextMuted;
                lblX.Location = new Point(114, 4);
                lblX.Size = new Size(18, 18);
                lblX.TextAlign = ContentAlignment.MiddleCenter;
                lblX.Cursor = Cursors.Hand;
                lblX.Click += delegate { CloseTab(capIdx); };

                pill.Controls.Add(lblName);
                pill.Controls.Add(lblX);
                tabStrip.Controls.Add(pill);
            }

            RoundedButton btnPlus = new RoundedButton();
            btnPlus.Text = "+";
            btnPlus.Size = new Size(26, 26);
            btnPlus.CornerRadius = 6;
            btnPlus.NormalColor = Color.FromArgb(30, 36, 56);
            btnPlus.Click += delegate { AddNewTab("untitled.luau", "", GetSelectedLanguage(), ""); };
            tabStrip.Controls.Add(btnPlus);

            tabStrip.ResumeLayout();
        }

        private void SaveEditorIntoCurrentTab()
        {
            if (editorBox == null || activeTabIndex < 0 || activeTabIndex >= openTabs.Count) return;
            openTabs[activeTabIndex].Content = editorBox.Text;
            openTabs[activeTabIndex].CursorPos = editorBox.SelectionStart;
            openTabs[activeTabIndex].Language = GetSelectedLanguage();
        }

        private void LoadTabIntoEditor(int idx)
        {
            if (idx < 0 || idx >= openTabs.Count) return;
            isSwitchingTab = true;
            TabState t = openTabs[idx];
            editorBox.Text = t.Content ?? "";
            if (cbLang.Items.Contains(t.Language)) cbLang.SelectedItem = t.Language;
            else cbLang.SelectedIndex = 0;

            int pos = Math.Max(0, Math.Min(editorBox.TextLength, t.CursorPos));
            editorBox.SelectionStart = pos;
            editorBox.SelectionLength = 0;
            isSwitchingTab = false;

            ApplySyntaxHighlighting();
            RunProblemsCheck();
            UpdateStatusBar();
            lineGutter.Invalidate();
        }

        private void SaveSessionNow()
        {
            SaveEditorIntoCurrentTab();
            SessionData ses = new SessionData();
            ses.ActiveIndex = activeTabIndex;
            ses.Tabs = openTabs;
            AppDataStore.SaveSession(ses);
        }

        // ==================== エディタ機能（色分け・問題チェック） ====================

        private string GetSelectedLanguage()
        {
            return cbLang.SelectedItem != null ? cbLang.SelectedItem.ToString() : "Luau";
        }

        private void EditorBox_KeyDown(object sender, KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Tab)
            {
                e.SuppressKeyPress = true;
                editorBox.SelectedText = "    ";
                return;
            }
            if (e.KeyCode == Keys.Enter)
            {
                int idx = editorBox.SelectionStart;
                int line = editorBox.GetLineFromCharIndex(idx);
                if (line >= 0 && line < editorBox.Lines.Length)
                {
                    string curLine = editorBox.Lines[line];
                    Match m = Regex.Match(curLine, @"^[ \t]+");
                    string indent = m.Success ? m.Value : "";
                    e.SuppressKeyPress = true;
                    editorBox.SelectedText = "\n" + indent;
                }
            }
        }

        private void ApplySyntaxHighlighting()
        {
            if (editorBox == null || editorBox.IsDisposed || isHighlighting) return;
            if (editorBox.TextLength > 60000) return;

            isHighlighting = true;
            int selStart = editorBox.SelectionStart;
            int selLen = editorBox.SelectionLength;
            Point scrollPos = Point.Empty;
            SendMessagePtr(editorBox.Handle, EM_GETSCROLLPOS, IntPtr.Zero, ref scrollPos);
            SendMessage(editorBox.Handle, WM_SETREDRAW, 0, 0);

            try
            {
                string text = editorBox.Text;
                string lang = GetSelectedLanguage();

                editorBox.SelectAll();
                editorBox.SelectionColor = UiTheme.TextPrimary;

                if (lang == "Luau")
                {
                    ColorByRegex(text, @"\b(local|function|end|if|then|else|elseif|for|in|do|while|repeat|until|return|break|continue|and|or|not|true|false|nil|export|type)\b", Color.FromArgb(148, 162, 255));
                    ColorByRegex(text, @"\b(print|warn|error|pairs|ipairs|next|typeof|tostring|tonumber|pcall|xpcall|task|game|workspace|script|Instance|Vector3|CFrame|Color3)\b", Color.FromArgb(108, 204, 240));
                    ColorByRegex(text, @"\b\d+(\.\d+)?\b", Color.FromArgb(238, 184, 118));
                    ColorByRegex(text, "\"(\\\\.|[^\"\\\\])*\"|'(\\\\.|[^'\\\\])*'", Color.FromArgb(156, 224, 148));
                    ColorByRegex(text, @"--[^\r\n]*", Color.FromArgb(116, 128, 160));
                }
                else if (lang == "C#")
                {
                    ColorByRegex(text, @"\b(using|namespace|public|private|protected|internal|class|struct|interface|static|void|int|float|double|string|bool|var|new|return|if|else|for|foreach|in|while|switch|case|break|continue|try|catch|finally|true|false|null|async|await)\b", Color.FromArgb(148, 162, 255));
                    ColorByRegex(text, @"\b(Console|List|Dictionary|StringBuilder|Math|DateTime|Task)\b", Color.FromArgb(108, 204, 240));
                    ColorByRegex(text, @"\b\d+(\.\d+)?f?\b", Color.FromArgb(238, 184, 118));
                    ColorByRegex(text, "\"(\\\\.|[^\"\\\\])*\"", Color.FromArgb(156, 224, 148));
                    ColorByRegex(text, @"//[^\r\n]*", Color.FromArgb(116, 128, 160));
                }
                else if (lang == "Python")
                {
                    ColorByRegex(text, @"\b(def|class|if|elif|else|for|while|break|continue|return|import|from|as|try|except|finally|with|lambda|yield|pass|raise|and|or|not|in|is|True|False|None|global|nonlocal|async|await)\b", Color.FromArgb(148, 162, 255));
                    ColorByRegex(text, @"\b(print|input|len|range|int|str|float|list|dict|set|tuple|open|type|isinstance|enumerate|zip|sum|min|max|abs)\b", Color.FromArgb(108, 204, 240));
                    ColorByRegex(text, @"\b\d+(\.\d+)?\b", Color.FromArgb(238, 184, 118));
                    ColorByRegex(text, "\"(\\\\.|[^\"\\\\])*\"|'(\\\\.|[^'\\\\])*'", Color.FromArgb(156, 224, 148));
                    ColorByRegex(text, @"#[^\r\n]*", Color.FromArgb(116, 128, 160));
                }
                else if (lang == "Shell")
                {
                    ColorByRegex(text, @"\b(if|then|else|elif|fi|for|in|do|done|while|until|case|esac|function|return|exit|export|local|readonly|source|break|continue)\b", Color.FromArgb(148, 162, 255));
                    ColorByRegex(text, @"\b(echo|printf|read|cd|ls|cp|mv|rm|mkdir|touch|cat|grep|sed|awk|chmod|chown|find|sudo|apt|python3|bash|g\+\+|gcc|curl|wget)\b", Color.FromArgb(108, 204, 240));
                    ColorByRegex(text, @"\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]+\}", Color.FromArgb(238, 184, 118));
                    ColorByRegex(text, "\"(\\\\.|[^\"\\\\])*\"|'[^']*'", Color.FromArgb(156, 224, 148));
                    ColorByRegex(text, @"#[^\r\n]*", Color.FromArgb(116, 128, 160));
                }
                else // C++
                {
                    ColorByRegex(text, @"#\s*(include|define|ifdef|ifndef|endif|pragma)\b", Color.FromArgb(214, 148, 255));
                    ColorByRegex(text, @"\b(int|long|short|float|double|char|bool|void|auto|const|static|class|struct|namespace|using|return|if|else|for|while|do|switch|case|break|continue|public|private|protected|new|delete|nullptr|true|false|template|typename)\b", Color.FromArgb(148, 162, 255));
                    ColorByRegex(text, @"\b(std|cout|cin|endl|string|vector|map|unique_ptr|shared_ptr)\b", Color.FromArgb(108, 204, 240));
                    ColorByRegex(text, @"\b\d+(\.\d+)?f?\b", Color.FromArgb(238, 184, 118));
                    ColorByRegex(text, "\"(\\\\.|[^\"\\\\])*\"", Color.FromArgb(156, 224, 148));
                    ColorByRegex(text, @"//[^\r\n]*", Color.FromArgb(116, 128, 160));
                }
            }
            catch { }
            finally
            {
                editorBox.Select(Math.Min(selStart, editorBox.TextLength), Math.Min(selLen, Math.Max(0, editorBox.TextLength - selStart)));
                SendMessagePtr(editorBox.Handle, EM_SETSCROLLPOS, IntPtr.Zero, ref scrollPos);
                SendMessage(editorBox.Handle, WM_SETREDRAW, 1, 0);
                editorBox.Invalidate();
                isHighlighting = false;
            }
        }

        private void ColorByRegex(string text, string pattern, Color color)
        {
            foreach (Match m in Regex.Matches(text, pattern))
            {
                editorBox.Select(m.Index, m.Length);
                editorBox.SelectionColor = color;
            }
        }

        private void ShowFindBar(bool focusReplace)
        {
            SwitchPage(editorPage, "Editor");
            findBar.Visible = true;
            if (!string.IsNullOrEmpty(editorBox.SelectedText) && !editorBox.SelectedText.Contains("\n"))
            {
                txtFind.Text = editorBox.SelectedText;
            }
            UpdateFindCount();
            if (focusReplace) { txtReplace.Focus(); txtReplace.SelectAll(); }
            else { txtFind.Focus(); txtFind.SelectAll(); }
        }

        private void UpdateFindCount()
        {
            string q = txtFind.Text;
            if (string.IsNullOrEmpty(q)) { lblFindCount.Text = "0件"; return; }
            int count = 0;
            int idx = 0;
            string src = editorBox.Text;
            while ((idx = src.IndexOf(q, idx, StringComparison.OrdinalIgnoreCase)) >= 0)
            {
                count++;
                idx += q.Length;
            }
            lblFindCount.Text = count + "件";
        }

        private void FindTextStep(bool forward)
        {
            string q = txtFind.Text;
            if (string.IsNullOrEmpty(q) || editorBox.TextLength == 0) return;
            string src = editorBox.Text;
            int idx = -1;

            if (forward)
            {
                int start = Math.Min(src.Length, editorBox.SelectionStart + editorBox.SelectionLength);
                idx = src.IndexOf(q, start, StringComparison.OrdinalIgnoreCase);
                if (idx < 0) idx = src.IndexOf(q, 0, StringComparison.OrdinalIgnoreCase);
            }
            else
            {
                int start = Math.Max(0, editorBox.SelectionStart - 1);
                if (src.Length > 0 && start >= 0)
                {
                    idx = src.LastIndexOf(q, start, StringComparison.OrdinalIgnoreCase);
                }
                if (idx < 0) idx = src.LastIndexOf(q, src.Length - 1, StringComparison.OrdinalIgnoreCase);
            }

            if (idx >= 0)
            {
                editorBox.Select(idx, q.Length);
                editorBox.ScrollToCaret();
            }
            UpdateFindCount();
        }

        private void ReplaceCurrentMatch()
        {
            string q = txtFind.Text;
            if (string.IsNullOrEmpty(q)) return;
            if (string.Equals(editorBox.SelectedText, q, StringComparison.OrdinalIgnoreCase))
            {
                editorBox.SelectedText = txtReplace.Text;
            }
            FindTextStep(true);
        }

        private void ReplaceAllMatches()
        {
            string q = txtFind.Text;
            if (string.IsNullOrEmpty(q)) return;
            string rep = txtReplace.Text;
            int count = Regex.Matches(editorBox.Text, Regex.Escape(q), RegexOptions.IgnoreCase).Count;
            if (count == 0) return;
            editorBox.Text = Regex.Replace(editorBox.Text, Regex.Escape(q), rep.Replace("$", "$$"), RegexOptions.IgnoreCase);
            UpdateFindCount();
            LogOutput(count + " 件を置換しました。");
        }

        private void RunProblemsCheck()
        {
            problemsList.Items.Clear();
            string text = editorBox.Text;
            string lang = GetSelectedLanguage();
            string[] lines = text.Split(new string[] { "\r\n", "\n" }, StringSplitOptions.None);

            Stack<KeyValuePair<char, int>> brStack = new Stack<KeyValuePair<char, int>>();
            bool inBlockComment = false;

            for (int li = 0; li < lines.Length; li++)
            {
                int ln = li + 1;
                string line = lines[li];
                bool inStr = false;
                char strCh = '\0';

                for (int i = 0; i < line.Length; i++)
                {
                    char c = line[i];
                    char next = (i + 1 < line.Length) ? line[i + 1] : '\0';

                    if (inBlockComment)
                    {
                        if (lang == "Luau" && c == ']' && next == ']') { inBlockComment = false; i++; }
                        else if (lang != "Luau" && c == '*' && next == '/') { inBlockComment = false; i++; }
                        continue;
                    }

                    if (!inStr)
                    {
                        if (lang == "Luau" && c == '-' && next == '-')
                        {
                            if (i + 3 < line.Length && line[i + 2] == '[' && line[i + 3] == '[') { inBlockComment = true; i += 3; continue; }
                            break;
                        }
                        if ((lang == "Python" || lang == "Shell") && c == '#') break;
                        if (lang != "Luau" && c == '/' && next == '/') break;
                        if (lang != "Luau" && c == '/' && next == '*') { inBlockComment = true; i++; continue; }

                        if (c == '"' || c == '\'') { inStr = true; strCh = c; continue; }

                        if (c == '(' || c == '{' || c == '[')
                        {
                            brStack.Push(new KeyValuePair<char, int>(c, ln));
                        }
                        else if (c == ')' || c == '}' || c == ']')
                        {
                            if (brStack.Count == 0)
                            {
                                problemsList.Items.Add("Ln " + ln + ": 余分な閉じ括弧 '" + c + "' があります。");
                            }
                            else
                            {
                                KeyValuePair<char, int> top = brStack.Pop();
                                bool match = (top.Key == '(' && c == ')') || (top.Key == '{' && c == '}') || (top.Key == '[' && c == ']');
                                if (!match)
                                {
                                    problemsList.Items.Add("Ln " + ln + ": 括弧が対応していません（開いた位置: Ln " + top.Value + " の '" + top.Key + "'、閉じた文字: '" + c + "'）。");
                                }
                            }
                        }
                    }
                    else
                    {
                        if (c == '\\') { i++; continue; }
                        if (c == strCh) { inStr = false; }
                    }
                }

                if (inStr)
                {
                    problemsList.Items.Add("Ln " + ln + ": 文字列 (" + strCh + ") が閉じられていません。");
                }
            }

            while (brStack.Count > 0)
            {
                KeyValuePair<char, int> unclosed = brStack.Pop();
                problemsList.Items.Add("Ln " + unclosed.Value + ": 開き括弧 '" + unclosed.Key + "' が閉じられていません。");
            }

            if (lang == "Luau")
            {
                int openers = Regex.Matches(text, @"\b(function|if|for|while)\b").Count;
                int closers = Regex.Matches(text, @"\bend\b").Count;
                if (openers != closers)
                {
                    problemsList.Items.Add("Luau 警告: function/if/for/while (" + openers + ") と end (" + closers + ") の数が一致していません。");
                }
                int reps = Regex.Matches(text, @"\brepeat\b").Count;
                int unts = Regex.Matches(text, @"\buntil\b").Count;
                if (reps != unts)
                {
                    problemsList.Items.Add("Luau 警告: repeat (" + reps + ") と until (" + unts + ") の数が一致していません。");
                }
            }

            problemsCount = problemsList.Items.Count;
            UpdateBottomTabLabels();
        }

        private void UpdateStatusBar()
        {
            if (editorBox == null) return;
            string title = (activeTabIndex >= 0 && activeTabIndex < openTabs.Count) ? openTabs[activeTabIndex].Title : "untitled";
            int chars = editorBox.TextLength;
            int idx = editorBox.SelectionStart;
            int line = editorBox.GetLineFromCharIndex(idx) + 1;
            int col = idx - editorBox.GetFirstCharIndexOfCurrentLine() + 1;

            lblStatusLeft.Text = string.Format("{0}   ({1} chars)", title, chars);
            lblStatusRight.Text = string.Format("Ln {0}, Col {1}   |   Spaces: 4   |   UTF-8   |   {2}", line, col, GetSelectedLanguage());
        }

        private void SelectBottomTab(int idx)
        {
            activeBottomTab = idx;
            btnTabOutput.IsActive = (idx == 0);
            btnTabProblems.IsActive = (idx == 1);
            btnTabTerminal.IsActive = (idx == 2);
            btnTabOutput.Invalidate();
            btnTabProblems.Invalidate();
            btnTabTerminal.Invalidate();

            outputBox.Visible = (idx == 0);
            problemsList.Visible = (idx == 1);
            terminalPanel.Visible = (idx == 2);
        }

        private void UpdateBottomTabLabels()
        {
            btnTabOutput.Text = "Output " + outputCount;
            btnTabProblems.Text = "Problems " + problemsCount;
            btnTabOutput.Invalidate();
            btnTabProblems.Invalidate();
        }

        private void LogOutput(string msg)
        {
            if (outputBox == null || outputBox.IsDisposed) return;
            outputCount++;
            outputBox.AppendText("[" + DateTime.Now.ToString("HH:mm:ss") + "] " + msg + "\n");
            outputBox.SelectionStart = outputBox.TextLength;
            outputBox.ScrollToCaret();
            UpdateBottomTabLabels();
        }

        private void RunTerminalCommand(string cmd)
        {
            terminalOut.AppendText("\n> " + cmd + "\n");
            string workDir = (!string.IsNullOrEmpty(appSettings.LastFolder) && Directory.Exists(appSettings.LastFolder))
                ? appSettings.LastFolder
                : AppDomain.CurrentDomain.BaseDirectory;

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo("cmd.exe", "/c " + cmd);
                    psi.WorkingDirectory = workDir;
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = true;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    using (Process p = Process.Start(psi))
                    {
                        string o = p.StandardOutput.ReadToEnd();
                        string er = p.StandardError.ReadToEnd();
                        p.WaitForExit(10000);
                        string res = (o + er).Trim();
                        if (string.IsNullOrEmpty(res)) res = "(出力なし)";
                        BeginInvokeSafe(delegate
                        {
                            terminalOut.AppendText(res + "\n");
                            terminalOut.SelectionStart = terminalOut.TextLength;
                            terminalOut.ScrollToCaret();
                        });
                    }
                }
                catch (Exception ex)
                {
                    BeginInvokeSafe(delegate { terminalOut.AppendText("エラー: " + ex.Message + "\n"); });
                }
            });
        }

        // ==================== ファイル & テンプレ ====================

        private void OpenFileDialogToTab()
        {
            using (OpenFileDialog ofd = new OpenFileDialog { Filter = "コードファイル|*.luau;*.lua;*.py;*.sh;*.cs;*.cpp;*.h;*.c;*.txt|すべてのファイル|*.*" })
            {
                if (ofd.ShowDialog() == DialogResult.OK) OpenFilePathToTab(ofd.FileName);
            }
        }

        private void OpenFilePathToTab(string path)
        {
            try
            {
                string content = File.ReadAllText(path, Encoding.UTF8);
                string ext = Path.GetExtension(path).ToLowerInvariant();
                string lang = "Luau";
                if (ext == ".cs") lang = "C#";
                else if (ext == ".cpp" || ext == ".h" || ext == ".hpp" || ext == ".c" || ext == ".cc") lang = "C++";
                else if (ext == ".py") lang = "Python";
                else if (ext == ".sh") lang = "Shell";
                SwitchPage(editorPage, "Editor");
                AddNewTab(Path.GetFileName(path), path, lang, content);
                LogOutput("ファイルを開きました: " + path);
            }
            catch (Exception ex)
            {
                LogOutput("読み込み失敗: " + ex.Message);
            }
        }

        private void SaveCurrentTab()
        {
            SaveEditorIntoCurrentTab();
            if (activeTabIndex < 0 || activeTabIndex >= openTabs.Count) return;
            TabState t = openTabs[activeTabIndex];
            if (string.IsNullOrEmpty(t.FilePath))
            {
                using (SaveFileDialog sfd = new SaveFileDialog { FileName = t.Title, Filter = "コードファイル|*.luau;*.lua;*.py;*.sh;*.cs;*.cpp;*.h;*.c;*.txt|すべてのファイル|*.*" })
                {
                    if (sfd.ShowDialog() != DialogResult.OK) return;
                    t.FilePath = sfd.FileName;
                    t.Title = Path.GetFileName(sfd.FileName);
                }
            }
            try
            {
                File.WriteAllText(t.FilePath, t.Content, new UTF8Encoding(true));
                t.IsDirty = false;
                RebuildTabStrip();
                UpdateStatusBar();
                LogOutput("保存しました: " + t.FilePath);
            }
            catch (Exception ex)
            {
                LogOutput("保存失敗: " + ex.Message);
            }
        }

        private void InsertTemplate()
        {
            string lang = GetSelectedLanguage();
            if (lang == "Luau")
            {
                editorBox.Text = "-- ArcStudio Luau Template\r\nlocal Players = game:GetService(\"Players\")\r\n\r\nlocal function onJoin(player)\r\n    print(\"Joined:\", player.Name)\r\nend\r\n\r\nPlayers.PlayerAdded:Connect(onJoin)\r\n";
            }
            else if (lang == "C#")
            {
                editorBox.Text = "using System;\r\n\r\nnamespace Demo\r\n{\r\n    class Program\r\n    {\r\n        static void Main()\r\n        {\r\n            Console.WriteLine(\"Hello from C#!\");\r\n        }\r\n    }\r\n}\r\n";
            }
            else if (lang == "Python")
            {
                editorBox.Text = "# ArcStudio Python Template\r\nname = input(\"名前を入力: \")\r\nprint(\"Hello, \" + name + \"!\")\r\n";
            }
            else if (lang == "Shell")
            {
                editorBox.Text = "#!/usr/bin/env bash\r\n# ArcStudio Shell Template\r\necho \"Hello from WSL!\"\r\n";
            }
            else
            {
                editorBox.Text = "#include <iostream>\r\n\r\nint main() {\r\n    std::cout << \"Hello from C++!\" << std::endl;\r\n    return 0;\r\n}\r\n";
            }
            ApplySyntaxHighlighting();
            RunProblemsCheck();
        }

        private void PickExplorerFolder()
        {
            using (FolderBrowserDialog fbd = new FolderBrowserDialog())
            {
                if (fbd.ShowDialog() == DialogResult.OK)
                {
                    appSettings.LastFolder = fbd.SelectedPath;
                    AppDataStore.SaveSettings(appSettings);
                    RefreshSidebarList();
                    LogOutput("フォルダを開きました: " + fbd.SelectedPath);
                }
            }
        }

        // ==================== サイドバー & お気に入り ====================

        private void RefreshSidebarList()
        {
            string filter = (sideSearchBox != null ? sideSearchBox.Text.Trim().ToLowerInvariant() : "");
            sideListPanel.SuspendLayout();
            sideListPanel.Controls.Clear();

            int shownSaved = 0;
            foreach (FavoriteItem fav in favorites)
            {
                if (!string.IsNullOrEmpty(filter) && !fav.Title.ToLowerInvariant().Contains(filter)) continue;
                shownSaved++;
                FavoriteItem cap = fav;
                RoundedButton b = new RoundedButton();
                b.Text = "★ " + cap.Title;
                b.Size = new Size(190, 26);
                b.Margin = new Padding(0, 0, 0, 4);
                b.CornerRadius = 6;
                b.NormalColor = Color.FromArgb(26, 32, 50);
                b.HoverColor = Color.FromArgb(42, 52, 82);
                b.AlignFlags = TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
                b.TextPaddingLeft = 8;
                b.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Regular);
                b.Click += delegate
                {
                    SwitchPage(editorPage, "Editor");
                    AddNewTab(cap.Title, "", cap.Language, cap.Content);
                };
                sideListPanel.Controls.Add(b);
            }

            if (!string.IsNullOrEmpty(appSettings.LastFolder) && Directory.Exists(appSettings.LastFolder))
            {
                try
                {
                    string[] files = Directory.GetFiles(appSettings.LastFolder);
                    foreach (string f in files.Take(40))
                    {
                        string name = Path.GetFileName(f);
                        if (!string.IsNullOrEmpty(filter) && !name.ToLowerInvariant().Contains(filter)) continue;
                        string capPath = f;
                        RoundedButton b = new RoundedButton();
                        b.Text = "📄 " + name;
                        b.Size = new Size(190, 24);
                        b.Margin = new Padding(0, 0, 0, 3);
                        b.CornerRadius = 6;
                        b.NormalColor = Color.FromArgb(20, 25, 40);
                        b.HoverColor = Color.FromArgb(36, 44, 70);
                        b.AlignFlags = TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
                        b.TextPaddingLeft = 8;
                        b.Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Regular);
                        b.Click += delegate { OpenFilePathToTab(capPath); };
                        sideListPanel.Controls.Add(b);
                    }
                }
                catch { }
            }

            if (sideListPanel.Controls.Count == 0)
            {
                Label lEmpty = new Label { Text = "(保存スクリプトなし)", ForeColor = Color.FromArgb(110, 120, 148), Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.2f, FontStyle.Regular), AutoSize = true, Margin = new Padding(4, 6, 0, 0) };
                sideListPanel.Controls.Add(lEmpty);
            }

            lblSavedCount.Text = "★ SAVED (" + favorites.Count + ")";
            sideListPanel.ResumeLayout();
        }

        private void SaveCurrentToFavorites()
        {
            SaveEditorIntoCurrentTab();
            if (activeTabIndex < 0 || activeTabIndex >= openTabs.Count) return;
            TabState t = openTabs[activeTabIndex];
            FavoriteItem item = new FavoriteItem
            {
                Id = Guid.NewGuid().ToString("N"),
                Title = t.Title,
                Language = t.Language,
                Source = "Local",
                Content = t.Content,
                CreatedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm")
            };
            favorites.Insert(0, item);
            AppDataStore.SaveFavorites(favorites);
            RefreshSidebarList();
            RefreshFavoritesPage();
            LogOutput("お気に入りに保存しました: " + item.Title);
        }

        private void RefreshFavoritesPage()
        {
            if (favListFlow == null) return;
            favListFlow.SuspendLayout();
            favListFlow.Controls.Clear();

            if (favorites.Count == 0)
            {
                favListFlow.Controls.Add(new Label { Text = "まだ保存されたスクリプトがありません。エディタの「★ Fav」や Script Hub から追加してね。", ForeColor = UiTheme.TextMuted, AutoSize = true, Margin = new Padding(4, 12, 0, 0) });
            }
            else
            {
                foreach (FavoriteItem fav in favorites)
                {
                    FavoriteItem cap = fav;
                    RoundedPanel card = new RoundedPanel { Size = new Size(620, 74), CornerRadius = 9, FillColor = UiTheme.CardBgAlt, BorderColor = UiTheme.BorderColor, Margin = new Padding(0, 0, 0, 8) };
                    Label lt = new Label { Text = "★ " + cap.Title + "  [" + cap.Language + "]", ForeColor = UiTheme.TextPrimary, Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.6f, FontStyle.Bold), Location = new Point(12, 10), Size = new Size(420, 20), AutoEllipsis = true };
                    Label ls = new Label { Text = cap.Source + "  •  " + cap.CreatedAt, ForeColor = UiTheme.TextMuted, Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Regular), Location = new Point(14, 34), AutoSize = true };

                    RoundedButton bOpen = MakeToolBtn("開く", UiTheme.AccentBlue, 68);
                    bOpen.Location = new Point(464, 24);
                    bOpen.Click += delegate
                    {
                        SwitchPage(editorPage, "Editor");
                        AddNewTab(cap.Title, "", cap.Language, cap.Content);
                    };

                    RoundedButton bDel = MakeToolBtn("削除", UiTheme.AccentRose, 64);
                    bDel.Location = new Point(540, 24);
                    bDel.Click += delegate
                    {
                        favorites.Remove(cap);
                        AppDataStore.SaveFavorites(favorites);
                        RefreshSidebarList();
                        RefreshFavoritesPage();
                    };

                    card.Controls.Add(lt);
                    card.Controls.Add(ls);
                    card.Controls.Add(bOpen);
                    card.Controls.Add(bDel);
                    favListFlow.Controls.Add(card);
                }
            }
            favListFlow.ResumeLayout();
        }

        // ==================== ScriptBlox API ====================

        private void FetchScriptBlox(string query)
        {
            lblHubStatus.Text = "取得中...";
            hubResultsFlow.Controls.Clear();

            string url = string.IsNullOrEmpty(query)
                ? "https://scriptblox.com/api/script/fetch"
                : "https://scriptblox.com/api/script/search?q=" + Uri.EscapeDataString(query);

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    using (WebClient wc = new WebClient())
                    {
                        wc.Encoding = Encoding.UTF8;
                        wc.Headers.Add("User-Agent", "ArcStudio/2.1");
                        string json = wc.DownloadString(url);
                        JavaScriptSerializer js = new JavaScriptSerializer();
                        js.MaxJsonLength = 10 * 1024 * 1024;
                        Dictionary<string, object> root = js.Deserialize<Dictionary<string, object>>(json);
                        Dictionary<string, object> result = root != null && root.ContainsKey("result") ? root["result"] as Dictionary<string, object> : null;
                        System.Collections.ArrayList scripts = result != null && result.ContainsKey("scripts") ? result["scripts"] as System.Collections.ArrayList : null;

                        BeginInvokeSafe(delegate
                        {
                            hubResultsFlow.SuspendLayout();
                            hubResultsFlow.Controls.Clear();
                            if (scripts == null || scripts.Count == 0)
                            {
                                lblHubStatus.Text = "0件";
                                hubResultsFlow.Controls.Add(new Label { Text = "見つかりませんでした。", ForeColor = UiTheme.TextMuted, AutoSize = true });
                            }
                            else
                            {
                                lblHubStatus.Text = scripts.Count + "件";
                                foreach (object obj in scripts)
                                {
                                    Dictionary<string, object> sc = obj as Dictionary<string, object>;
                                    if (sc == null) continue;
                                    AddHubCard(sc);
                                }
                            }
                            hubResultsFlow.ResumeLayout();
                        });
                    }
                }
                catch (Exception ex)
                {
                    BeginInvokeSafe(delegate
                    {
                        lblHubStatus.Text = "エラー";
                        hubResultsFlow.Controls.Add(new Label { Text = "取得に失敗しました: " + ex.Message, ForeColor = Color.FromArgb(248, 128, 128), AutoSize = true });
                    });
                }
            });
        }

        private void AddHubCard(Dictionary<string, object> sc)
        {
            string title = sc.ContainsKey("title") && sc["title"] != null ? sc["title"].ToString() : "Untitled";
            string slug = sc.ContainsKey("slug") && sc["slug"] != null ? sc["slug"].ToString() : "";
            if (string.IsNullOrEmpty(slug) && sc.ContainsKey("_id") && sc["_id"] != null) slug = sc["_id"].ToString();
            string gameName = "Universal";
            if (sc.ContainsKey("game") && sc["game"] is Dictionary<string, object>)
            {
                Dictionary<string, object> gm = (Dictionary<string, object>)sc["game"];
                if (gm.ContainsKey("name") && gm["name"] != null) gameName = gm["name"].ToString();
            }
            bool verified = sc.ContainsKey("verified") && sc["verified"] is bool && (bool)sc["verified"];
            bool hasKey = sc.ContainsKey("key") && sc["key"] is bool && (bool)sc["key"];
            string views = sc.ContainsKey("views") && sc["views"] != null ? sc["views"].ToString() : "0";

            RoundedPanel card = new RoundedPanel { Size = new Size(304, 114), CornerRadius = 10, FillColor = UiTheme.CardBgAlt, BorderColor = UiTheme.BorderColor, Margin = new Padding(0, 0, 10, 10) };

            Label lt = new Label { Text = title, ForeColor = UiTheme.TextPrimary, Font = UiTheme.SafeFont(UiTheme.UiFontName, 9.2f, FontStyle.Bold), Location = new Point(12, 10), Size = new Size(280, 22), AutoEllipsis = true };
            Label lg = new Label { Text = gameName + "  •  " + views + " views", ForeColor = UiTheme.TextMuted, Font = UiTheme.SafeFont(UiTheme.UiFontName, 8.0f, FontStyle.Regular), Location = new Point(12, 34), Size = new Size(280, 18), AutoEllipsis = true };
            string badges = (verified ? "✔ Verified  " : "") + (hasKey ? "🔑 Key" : "No Key");
            Label lb = new Label { Text = badges, ForeColor = verified ? Color.FromArgb(128, 228, 174) : UiTheme.TextMuted, Font = UiTheme.SafeFont(UiTheme.UiFontName, 7.8f, FontStyle.Bold), Location = new Point(12, 54), AutoSize = true };

            RoundedButton btnLoad = MakeToolBtn("エディタで開く", UiTheme.AccentBlue, 118);
            btnLoad.Location = new Point(12, 78);
            btnLoad.Click += delegate { LoadScriptBloxRaw(slug, title, false); };

            RoundedButton btnFavHub = MakeToolBtn("★ Fav", UiTheme.AccentGold, 68);
            btnFavHub.Location = new Point(138, 78);
            btnFavHub.Click += delegate { LoadScriptBloxRaw(slug, title, true); };

            card.Controls.Add(lt);
            card.Controls.Add(lg);
            card.Controls.Add(lb);
            card.Controls.Add(btnLoad);
            card.Controls.Add(btnFavHub);
            hubResultsFlow.Controls.Add(card);
        }

        private void LoadScriptBloxRaw(string slug, string title, bool addFavOnly)
        {
            if (string.IsNullOrEmpty(slug)) return;
            lblHubStatus.Text = "コード取得中...";
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    using (WebClient wc = new WebClient())
                    {
                        wc.Encoding = Encoding.UTF8;
                        wc.Headers.Add("User-Agent", "ArcStudio/2.1");
                        string raw = wc.DownloadString("https://scriptblox.com/api/script/raw/" + Uri.EscapeDataString(slug));
                        BeginInvokeSafe(delegate
                        {
                            lblHubStatus.Text = "取得完了";
                            if (addFavOnly)
                            {
                                favorites.Insert(0, new FavoriteItem
                                {
                                    Id = Guid.NewGuid().ToString("N"),
                                    Title = title,
                                    Language = "Luau",
                                    Source = "ScriptBlox",
                                    Content = raw,
                                    CreatedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm")
                                });
                                AppDataStore.SaveFavorites(favorites);
                                RefreshSidebarList();
                                LogOutput("ScriptBlox からお気に入りに追加しました: " + title);
                            }
                            else
                            {
                                SwitchPage(editorPage, "Editor");
                                AddNewTab(title + ".luau", "", "Luau", raw);
                                LogOutput("ScriptBlox から読み込みました: " + title);
                            }
                        });
                    }
                }
                catch (Exception ex)
                {
                    BeginInvokeSafe(delegate
                    {
                        lblHubStatus.Text = "取得失敗";
                        LogOutput("ScriptBlox 生コード取得エラー: " + ex.Message);
                    });
                }
            });
        }

        // ==================== Gemini AI 通信 & 使用量 ====================

        private void ToggleAiPanel()
        {
            aiCard.Visible = !aiCard.Visible;
        }

        private void SyncAiModelUi()
        {
            if (cbAiModel.Items.Contains(appSettings.DefaultModel)) cbAiModel.SelectedItem = appSettings.DefaultModel;
            else cbAiModel.SelectedIndex = 0;
        }

        private string CurrentModel()
        {
            return cbAiModel.SelectedItem != null ? cbAiModel.SelectedItem.ToString() : "gemini-4-hydrogen";
        }

        private void UpdateUsageUi()
        {
            string today = DateTime.Now.ToString("yyyy-MM-dd");
            if (usageData.DateKey != today)
            {
                usageData.DateKey = today;
                usageData.DailyCounts.Clear();
            }

            string m = CurrentModel();
            int daily = usageData.DailyCounts.ContainsKey(m) ? usageData.DailyCounts[m] : 0;
            long nowMs = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds;
            List<long> rec = usageData.RecentTicks.ContainsKey(m) ? usageData.RecentTicks[m] : new List<long>();
            rec.RemoveAll(t => nowMs - t > 60000);
            usageData.RecentTicks[m] = rec;

            lblUsageDaily.Text = "今日: " + daily + "回";
            lblUsageRpm.Text = "1分: " + rec.Count + "/" + usageData.LocalRpmLimit;
            rpmGauge.Ratio = (double)rec.Count / Math.Max(1, usageData.LocalRpmLimit);
            rpmGauge.Invalidate();

            DateTime nextMidnight = DateTime.Today.AddDays(1);
            TimeSpan rem = nextMidnight - DateTime.Now;
            lblCountdown.Text = string.Format("リセットまで {0:D2}:{1:D2}:{2:D2}", Math.Max(0, rem.Hours), Math.Max(0, rem.Minutes), Math.Max(0, rem.Seconds));

            lblTestBadge.Visible = string.IsNullOrEmpty(appSettings.ApiKey);
        }

        private void RecordUsage(string model)
        {
            int cur = usageData.DailyCounts.ContainsKey(model) ? usageData.DailyCounts[model] : 0;
            usageData.DailyCounts[model] = cur + 1;

            long nowMs = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds;
            if (!usageData.RecentTicks.ContainsKey(model)) usageData.RecentTicks[model] = new List<long>();
            usageData.RecentTicks[model].Add(nowMs);
            AppDataStore.SaveUsage(usageData);
            UpdateUsageUi();
        }

        private void ShowUsageDialog()
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("【ローカル集計の記録】");
            sb.AppendLine("日付: " + usageData.DateKey);
            sb.AppendLine("※ サーバー側の正確な残枠ではなく、このアプリで送信した回数のカウントです。");
            sb.AppendLine();
            foreach (string m in modelIds)
            {
                int c = usageData.DailyCounts.ContainsKey(m) ? usageData.DailyCounts[m] : 0;
                sb.AppendLine("・" + m + ": " + c + "回");
            }
            MessageBox.Show(sb.ToString(), "ArcStudio 利用状況", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private string GetStyleSystemPrompt()
        {
            string s = appSettings.AiStyle;
            if (s == "簡潔") return "日本語で要点だけを簡潔に答えてください。";
            if (s == "丁寧に解説") return "日本語で初心者にもわかりやすく段階的に丁寧に解説してください。";
            if (s == "コメントだけ") return "解説文は省き、コード内の日本語コメントを付けた修正コードだけを出力してください。";
            return "日本語で自然なエンジニアの相棒として的確に回答してください。";
        }

        private void SendAiAction(string action)
        {
            string code = editorBox.Text;
            string lang = GetSelectedLanguage();
            if (string.IsNullOrWhiteSpace(code))
            {
                AppendAiMessage("ArcStudio AI", "エディタが空だよ。コードを貼ってからボタンを押してね。", Color.FromArgb(248, 204, 88));
                return;
            }
            string instr = "";
            if (action == "explain") instr = "次の " + lang + " コードの構造と処理の流れをわかりやすく解剖・説明してください：\n\n" + code;
            else if (action == "bug") instr = "次の " + lang + " コードにあるバグ・落とし穴・改善点を指摘してください：\n\n" + code;
            else instr = "次の " + lang + " コードに読みやすい日本語コメントを追加した版を出力してください：\n\n" + code;
            SendAiPrompt(instr);
        }

        private void SendAiPrompt(string prompt)
        {
            if (string.IsNullOrWhiteSpace(prompt)) return;
            string model = CurrentModel();
            AppendAiMessage("あなた", prompt.Length > 240 ? prompt.Substring(0, 240) + "..." : prompt, Color.FromArgb(196, 214, 255));
            RecordUsage(model);

            if (string.IsNullOrEmpty(appSettings.ApiKey))
            {
                AppendAiMessage("TEST (" + model + ")", "テストモード応答です！スタイル設定「" + appSettings.AiStyle + "」で受信しました。\nHome / 設定 から Gemini API キーを保存すると実際の API 応答に切り替わります。", Color.FromArgb(248, 204, 108));
                return;
            }

            btnAiSend.Enabled = false;
            string key = appSettings.ApiKey;
            string sysPrompt = GetStyleSystemPrompt();

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    string endpoint = "https://generativelanguage.googleapis.com/v1beta/models/" + Uri.EscapeDataString(model) + ":generateContent";
                    JavaScriptSerializer js = new JavaScriptSerializer();
                    Dictionary<string, object> body = new Dictionary<string, object>();
                    body["systemInstruction"] = new Dictionary<string, object>
                    {
                        { "parts", new object[] { new Dictionary<string, object> { { "text", sysPrompt } } } }
                    };
                    body["contents"] = new object[]
                    {
                        new Dictionary<string, object>
                        {
                            { "parts", new object[] { new Dictionary<string, object> { { "text", prompt } } } }
                        }
                    };
                    string jsonPayload = js.Serialize(body);

                    HttpWebRequest req = (HttpWebRequest)WebRequest.Create(endpoint);
                    req.Method = "POST";
                    req.ContentType = "application/json; charset=utf-8";
                    req.Headers["X-goog-api-key"] = key;
                    req.Timeout = 60000;

                    byte[] bytes = Encoding.UTF8.GetBytes(jsonPayload);
                    req.ContentLength = bytes.Length;
                    using (Stream st = req.GetRequestStream())
                    {
                        st.Write(bytes, 0, bytes.Length);
                    }

                    using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                    using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        string respJson = sr.ReadToEnd();
                        Dictionary<string, object> parsed = js.Deserialize<Dictionary<string, object>>(respJson);
                        string reply = ExtractGeminiText(parsed);
                        BeginInvokeSafe(delegate
                        {
                            AppendAiMessage(model, reply, Color.FromArgb(148, 224, 184));
                            btnAiSend.Enabled = true;
                        });
                    }
                }
                catch (WebException wex)
                {
                    string errText = wex.Message;
                    if (wex.Response != null)
                    {
                        try
                        {
                            using (StreamReader sr = new StreamReader(wex.Response.GetResponseStream(), Encoding.UTF8))
                            {
                                errText = errText + "\n" + sr.ReadToEnd();
                            }
                        }
                        catch { }
                    }
                    BeginInvokeSafe(delegate
                    {
                        AppendAiMessage("API エラー", errText, Color.FromArgb(248, 128, 134));
                        btnAiSend.Enabled = true;
                    });
                }
                catch (Exception ex)
                {
                    BeginInvokeSafe(delegate
                    {
                        AppendAiMessage("エラー", ex.Message, Color.FromArgb(248, 128, 134));
                        btnAiSend.Enabled = true;
                    });
                }
            });
        }

        private string ExtractGeminiText(Dictionary<string, object> root)
        {
            try
            {
                if (root == null || !root.ContainsKey("candidates")) return "(応答が空でした)";
                System.Collections.ArrayList cands = root["candidates"] as System.Collections.ArrayList;
                if (cands == null || cands.Count == 0) return "(応答候補が空でした)";
                Dictionary<string, object> c0 = cands[0] as Dictionary<string, object>;
                Dictionary<string, object> content = c0["content"] as Dictionary<string, object>;
                System.Collections.ArrayList parts = content["parts"] as System.Collections.ArrayList;
                StringBuilder sb = new StringBuilder();
                foreach (object p in parts)
                {
                    Dictionary<string, object> pd = p as Dictionary<string, object>;
                    if (pd != null && pd.ContainsKey("text") && pd["text"] != null) sb.Append(pd["text"].ToString());
                }
                return sb.Length > 0 ? sb.ToString() : "(テキスト応答なし)";
            }
            catch
            {
                return "(応答の解析に失敗しました)";
            }
        }

        private void AppendAiMessage(string sender, string text, Color headerColor)
        {
            if (aiChatBox == null || aiChatBox.IsDisposed) return;
            aiChatBox.SelectionStart = aiChatBox.TextLength;
            aiChatBox.SelectionColor = headerColor;
            aiChatBox.SelectionFont = UiTheme.SafeFont(UiTheme.UiFontName, 8.4f, FontStyle.Bold);
            aiChatBox.AppendText(sender + " (" + DateTime.Now.ToString("HH:mm") + ")\n");

            aiChatBox.SelectionStart = aiChatBox.TextLength;
            aiChatBox.SelectionColor = UiTheme.TextPrimary;
            aiChatBox.SelectionFont = UiTheme.SafeFont(UiTheme.UiFontName, 8.7f, FontStyle.Regular);
            aiChatBox.AppendText(text + "\n\n");

            aiChatBox.SelectionStart = aiChatBox.TextLength;
            aiChatBox.ScrollToCaret();
        }

        // ==================== 設定の同期・適用・リセット ====================

        private void SyncSettingsToUi()
        {
            if (cbSetUiFont == null) return;
            if (cbSetUiFont.Items.Contains(appSettings.UiFontName)) cbSetUiFont.SelectedItem = appSettings.UiFontName;
            numSetUiSize.Value = Math.Max(numSetUiSize.Minimum, Math.Min(numSetUiSize.Maximum, (decimal)appSettings.UiFontSize));

            if (cbSetEdFont.Items.Contains(appSettings.EditorFontName)) cbSetEdFont.SelectedItem = appSettings.EditorFontName;
            numSetEdSize.Value = Math.Max(numSetEdSize.Minimum, Math.Min(numSetEdSize.Maximum, (decimal)appSettings.EditorFontSize));

            lblSetBgFile.Text = string.IsNullOrEmpty(appSettings.BgImagePath) ? "(なし)" : Path.GetFileName(appSettings.BgImagePath);
            tbSetBgOpacity.Value = Math.Max(0, Math.Min(100, appSettings.BgOpacity));
            lblSetBgOpacityVal.Text = tbSetBgOpacity.Value.ToString() + "%";

            chkSetAnim.Checked = appSettings.AnimEnabled;
            cbSetAnimSpeed.SelectedIndex = appSettings.AnimStep <= 0.09 ? 0 : (appSettings.AnimStep >= 0.20 ? 2 : 1);

            txtSetApiKey.Text = appSettings.ApiKey;
            if (cbSetDefModel.Items.Contains(appSettings.DefaultModel)) cbSetDefModel.SelectedItem = appSettings.DefaultModel;
            if (cbSetAiStyle.Items.Contains(appSettings.AiStyle)) cbSetAiStyle.SelectedItem = appSettings.AiStyle;
        }

        private void SaveSettingsFromUi()
        {
            if (cbSetUiFont.SelectedItem != null) appSettings.UiFontName = cbSetUiFont.SelectedItem.ToString();
            appSettings.UiFontSize = (float)numSetUiSize.Value;
            if (cbSetEdFont.SelectedItem != null) appSettings.EditorFontName = cbSetEdFont.SelectedItem.ToString();
            appSettings.EditorFontSize = (float)numSetEdSize.Value;
            appSettings.BgOpacity = tbSetBgOpacity.Value;
            appSettings.AnimEnabled = chkSetAnim.Checked;
            appSettings.AnimStep = cbSetAnimSpeed.SelectedIndex == 0 ? 0.08 : (cbSetAnimSpeed.SelectedIndex == 2 ? 0.24 : 0.14);
            appSettings.ApiKey = txtSetApiKey.Text.Trim();
            if (cbSetDefModel.SelectedItem != null) appSettings.DefaultModel = cbSetDefModel.SelectedItem.ToString();
            if (cbSetAiStyle.SelectedItem != null) appSettings.AiStyle = cbSetAiStyle.SelectedItem.ToString();

            AppDataStore.SaveSettings(appSettings);
            ApplyAllSettingsLive();
            SyncAiModelUi();
            UpdateUsageUi();
            LogOutput("設定を保存して反映しました。");
            MessageBox.Show("設定を保存して反映したよ！", "ArcStudio", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private void ApplyAllSettingsLive()
        {
            UiTheme.ApplySettings(appSettings);

            editorBox.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, UiTheme.EditorFontSize, FontStyle.Regular);
            outputBox.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, Math.Max(8.0f, UiTheme.EditorFontSize - 1.2f), FontStyle.Regular);
            terminalOut.Font = UiTheme.SafeMonoFont(UiTheme.EditorFontName, Math.Max(8.0f, UiTheme.EditorFontSize - 1.2f), FontStyle.Regular);

            ApplyUiFontRecursive(this);
            lineGutter.Invalidate();
            this.Invalidate(true);
        }

        private void ApplyUiFontRecursive(Control ctrl)
        {
            if (ctrl == editorBox || ctrl == outputBox || ctrl == terminalOut || ctrl == terminalInput || ctrl == lineGutter) return;
            if (ctrl is Button || ctrl is Label || ctrl is CheckBox || ctrl is ComboBox)
            {
                if (ctrl.Font != null && ctrl.Font.Size <= 11.5f)
                {
                    FontStyle st = ctrl.Font.Style;
                    ctrl.Font = UiTheme.SafeFont(UiTheme.UiFontName, UiTheme.UiFontSize, st);
                }
            }
            foreach (Control child in ctrl.Controls)
            {
                ApplyUiFontRecursive(child);
            }
        }

        private void ResetSettingsPrompt()
        {
            DialogResult dr = MessageBox.Show(
                "設定を初期値に戻しますか？\n「はい」= API キーだけ残してリセット\n「いいえ」= API キーも含めて全リセット\n「キャンセル」= 中止",
                "設定リセット",
                MessageBoxButtons.YesNoCancel,
                MessageBoxIcon.Question);
            if (dr == DialogResult.Cancel) return;

            string keepKey = (dr == DialogResult.Yes) ? appSettings.ApiKey : "";
            string keepFolder = appSettings.LastFolder;
            appSettings = new AppSettings();
            appSettings.ApiKey = keepKey;
            appSettings.LastFolder = keepFolder;

            AppDataStore.SaveSettings(appSettings);
            SyncSettingsToUi();
            ApplyAllSettingsLive();
            SyncAiModelUi();
            UpdateUsageUi();
            LogOutput("設定を初期値に戻しました。");
        }

        private void OpenDataFolder()
        {
            try
            {
                Process.Start("explorer.exe", AppDataStore.DataDir);
            }
            catch (Exception ex)
            {
                LogOutput("フォルダを開けません: " + ex.Message);
            }
        }

        // ==================== WSL 実行 ====================

        private string ToWslPath(string winPath)
        {
            if (string.IsNullOrEmpty(winPath)) return "";
            string full = Path.GetFullPath(winPath).Replace('\\', '/');
            if (full.Length >= 2 && full[1] == ':')
            {
                string drive = full.Substring(0, 1).ToLowerInvariant();
                return "/mnt/" + drive + full.Substring(2);
            }
            return full;
        }

        private void RunCurrentInWsl()
        {
            SaveEditorIntoCurrentTab();
            if (activeTabIndex < 0 || activeTabIndex >= openTabs.Count) return;
            TabState t = openTabs[activeTabIndex];

            if (string.IsNullOrEmpty(t.FilePath) || t.IsDirty)
            {
                if (!SaveTabByIndex(activeTabIndex)) return;
            }

            string ext = Path.GetExtension(t.FilePath).ToLowerInvariant();
            string wslPath = ToWslPath(t.FilePath);
            string wslDir = Path.GetDirectoryName(wslPath).Replace('\\', '/');
            string escPath = wslPath.Replace("'", "'\\''");
            string escDir = wslDir.Replace("'", "'\\''");
            string cmd = "";

            if (ext == ".py")
                cmd = "cd '" + escDir + "' && python3 '" + escPath + "'";
            else if (ext == ".sh")
                cmd = "cd '" + escDir + "' && bash '" + escPath + "'";
            else if (ext == ".cpp" || ext == ".cc")
                cmd = "cd '" + escDir + "' && g++ '" + escPath + "' -o /tmp/arc_run && /tmp/arc_run";
            else if (ext == ".c")
                cmd = "cd '" + escDir + "' && gcc '" + escPath + "' -o /tmp/arc_run && /tmp/arc_run";
            else
            {
                MessageBox.Show("WSL 実行は .py / .sh / .c / .cpp ファイルに対応しています。", "WSL 実行", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            LogOutput("WSL で実行します: " + Path.GetFileName(t.FilePath));
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "wsl.exe";
                psi.Arguments = "bash -lc \"" + cmd.Replace("\"", "\\\"") + "; echo; read -p 'Enterキーで閉じます...'\"";
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                LogOutput("WSL 起動エラー: " + ex.Message);
                MessageBox.Show("WSL を起動できませんでした:\n" + ex.Message, "WSL エラー", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        // ==================== GitHub Releases アップデート ====================

        private void CheckForUpdates()
        {
            LogOutput("アップデートを確認しています... (現在: v" + AppVersion + ")");
            string apiUrl = "https://api.github.com/repos/" + GitHubRepo + "/releases/latest";

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    string json = "";
                    using (WebClient wc = new WebClient())
                    {
                        wc.Encoding = Encoding.UTF8;
                        wc.Headers.Add("User-Agent", "ArcStudio/" + AppVersion);
                        json = wc.DownloadString(apiUrl);
                    }

                    JavaScriptSerializer js = new JavaScriptSerializer();
                    Dictionary<string, object> rel = js.Deserialize<Dictionary<string, object>>(json);
                    string tag = rel != null && rel.ContainsKey("tag_name") && rel["tag_name"] != null ? rel["tag_name"].ToString().Trim() : "";
                    string latestVer = tag.TrimStart('v', 'V');
                    string notes = rel != null && rel.ContainsKey("body") && rel["body"] != null ? rel["body"].ToString().Trim() : "";

                    string downloadUrl = "";
                    if (rel != null && rel.ContainsKey("assets") && rel["assets"] is System.Collections.ArrayList)
                    {
                        System.Collections.ArrayList assets = (System.Collections.ArrayList)rel["assets"];
                        foreach (object obj in assets)
                        {
                            Dictionary<string, object> a = obj as Dictionary<string, object>;
                            if (a == null) continue;
                            string name = a.ContainsKey("name") && a["name"] != null ? a["name"].ToString().ToLowerInvariant() : "";
                            string url = a.ContainsKey("browser_download_url") && a["browser_download_url"] != null ? a["browser_download_url"].ToString() : "";
                            if (name.EndsWith(".exe") && !string.IsNullOrEmpty(url)) { downloadUrl = url; break; }
                        }
                    }

                    BeginInvokeSafe(delegate
                    {
                        if (string.IsNullOrEmpty(latestVer))
                        {
                            MessageBox.Show("最新バージョン情報を取得できませんでした。", "アップデート確認", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                            return;
                        }
                        if (!IsNewerVersion(latestVer, AppVersion))
                        {
                            LogOutput("最新バージョンを使用中です (v" + AppVersion + ")。");
                            MessageBox.Show("すでに最新バージョン (v" + AppVersion + ") です！", "アップデート確認", MessageBoxButtons.OK, MessageBoxIcon.Information);
                            return;
                        }
                        if (string.IsNullOrEmpty(downloadUrl))
                        {
                            MessageBox.Show("新バージョン (v" + latestVer + ") が見つかりましたが、.exe が添付されていません。", "アップデート確認", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                            return;
                        }

                        string msg = "新しいバージョン v" + latestVer + " が公開されています！（現在: v" + AppVersion + "）\n\n";
                        if (!string.IsNullOrEmpty(notes)) msg += "【更新内容】\n" + (notes.Length > 260 ? notes.Substring(0, 260) + "..." : notes) + "\n\n";
                        msg += "今すぐダウンロードして自動アップデートしますか？";

                        if (MessageBox.Show(msg, "アップデート通知", MessageBoxButtons.YesNo, MessageBoxIcon.Information) == DialogResult.Yes)
                        {
                            DownloadAndApplyUpdate(downloadUrl, latestVer);
                        }
                    });
                }
                catch (Exception ex)
                {
                    BeginInvokeSafe(delegate
                    {
                        LogOutput("アップデート確認エラー: " + ex.Message);
                        MessageBox.Show("アップデート確認に失敗しました:\n" + ex.Message, "アップデート確認", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    });
                }
            });
        }

        private static bool IsNewerVersion(string remoteVer, string localVer)
        {
            try
            {
                Version r = new Version(remoteVer.Contains(".") ? remoteVer : remoteVer + ".0");
                Version l = new Version(localVer.Contains(".") ? localVer : localVer + ".0");
                return r > l;
            }
            catch
            {
                return !string.Equals(remoteVer, localVer, StringComparison.OrdinalIgnoreCase);
            }
        }

        private void DownloadAndApplyUpdate(string downloadUrl, string newVer)
        {
            string currentExe = Application.ExecutablePath;
            string newExe = currentExe + ".new";
            LogOutput("v" + newVer + " をダウンロードしています...");

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    using (WebClient wc = new WebClient())
                    {
                        wc.Headers.Add("User-Agent", "ArcStudio/" + AppVersion);
                        wc.DownloadFile(downloadUrl, newExe);
                    }
                    BeginInvokeSafe(delegate
                    {
                        try
                        {
                            SaveSessionNow();
                            AppDataStore.SaveSettings(appSettings);
                            string psCmd =
                                "Start-Sleep -Milliseconds 900; " +
                                "Move-Item -LiteralPath '" + newExe.Replace("'", "''") + "' -Destination '" + currentExe.Replace("'", "''") + "' -Force; " +
                                "Start-Process -FilePath '" + currentExe.Replace("'", "''") + "'";
                            ProcessStartInfo psi = new ProcessStartInfo();
                            psi.FileName = "powershell.exe";
                            psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"" + psCmd + "\"";
                            psi.UseShellExecute = false;
                            psi.CreateNoWindow = true;
                            Process.Start(psi);
                            Application.Exit();
                        }
                        catch (Exception ex)
                        {
                            MessageBox.Show("入れ替えに失敗しました:\n" + ex.Message, "アップデートエラー", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        }
                    });
                }
                catch (Exception ex)
                {
                    try { if (File.Exists(newExe)) File.Delete(newExe); } catch { }
                    BeginInvokeSafe(delegate
                    {
                        MessageBox.Show("ダウンロードに失敗しました:\n" + ex.Message, "アップデートエラー", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    });
                }
            });
        }

        // ==================== 雑多ヘルパー ====================

        private void DragWindow_MouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Left)
            {
                ReleaseCapture();
                SendMessage(this.Handle, WM_NCLBUTTONDOWN, HT_CAPTION, 0);
            }
        }

        private void ToggleMaximize()
        {
            this.WindowState = (this.WindowState == FormWindowState.Maximized)
                ? FormWindowState.Normal
                : FormWindowState.Maximized;
            UpdateMaximizeGlyph();
        }

        private void UpdateMaximizeGlyph()
        {
            if (btnMax != null) btnMax.Text = (this.WindowState == FormWindowState.Maximized) ? "❐" : "□";
        }

        private void BeginInvokeSafe(Action act)
        {
            if (this.IsDisposed || !this.IsHandleCreated) return;
            try { this.BeginInvoke(act); } catch { }
        }
    }
}
'@

# C# コードを UTF-8 (BOM 付き) で書き出す
[System.IO.File]::WriteAllText($csPath, $csCode, (New-Object System.Text.UTF8Encoding($true)))

function Invoke-CscBuild([bool]$withIcon) {
    $argsList = @(
        "/target:winexe",
        "/utf8output",
        "/optimize+",
        "/out:$exePath",
        "/r:System.dll",
        "/r:System.Core.dll",
        "/r:System.Data.dll",
        "/r:System.Drawing.dll",
        "/r:System.Windows.Forms.dll",
        "/r:System.Web.dll",
        "/r:System.Web.Extensions.dll",
        "/r:System.Xml.dll"
    )
    if ($withIcon -and (Test-Path $iconIcoPath)) {
        $argsList += "/win32icon:$iconIcoPath"
    }
    $argsList += $csPath

    $output = & $cscPath $argsList 2>&1
    return @{ Code = $LASTEXITCODE; Output = $output }
}

Write-Host "ArcStudio v2.1 をビルド中..." -ForegroundColor Cyan
$res = Invoke-CscBuild -withIcon $useIco
if ($res.Code -ne 0 -and $useIco) {
    Write-Host "アイコン埋め込み付きビルドに失敗したため、アイコン無しで再試行します..." -ForegroundColor Yellow
    $res = Invoke-CscBuild -withIcon $false
}

# 一時ファイルを片付け
Remove-Item $csPath -Force -ErrorAction SilentlyContinue
Remove-Item $iconIcoPath -Force -ErrorAction SilentlyContinue

if ($res.Code -ne 0) {
    Write-Host "ビルドエラーが発生しました:" -ForegroundColor Red
    $res.Output | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    exit 1
}

Write-Host "ビルド成功！ ArcStudio.exe を起動します..." -ForegroundColor Green
Start-Process -FilePath $exePath -WorkingDirectory $scriptDir