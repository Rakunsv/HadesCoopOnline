// El dibujo de la ventana: el porton del Inframundo y cuatro braseros, uno por jugador. Open va de 0 (cerrado) a 1
// (abierto) y sigue el avance de la instalacion: cada cuarto enciende un brasero con su color.
// Esta dibujado como el juego, con tinta negra y colores planos, pero no usa ninguna imagen suya.
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Media;
using System.Windows.Threading;

namespace Hco
{
    class Scene : FrameworkElement
    {
        public static readonly DependencyProperty OpenProperty = DependencyProperty.Register("Open", typeof(double), typeof(Scene),
            new FrameworkPropertyMetadata(0.0, (s, e) => ((Scene)s).DrawMoving()));
        public double Open { get { return (double)GetValue(OpenProperty); } set { SetValue(OpenProperty, value); } }

        public const double Wide = 900, High = 560;
        const double Floor = 262, Rim = 286, Middle = Wide / 2; // Rim: donde empieza el panel con el texto

        // ---- Colores y trazos ----

        static Color Rgb(int v, byte a = 255) { return Color.FromArgb(a, (byte)(v >> 16), (byte)(v >> 8), (byte)v); }
        static Color Fade(Color c, double a) { return Color.FromArgb((byte)(255 * Math.Max(0, Math.Min(1, a))), c.R, c.G, c.B); }
        static Color Mix(Color a, Color b, double t) { return Color.FromRgb((byte)(a.R + (b.R - a.R) * t), (byte)(a.G + (b.G - a.G) * t), (byte)(a.B + (b.B - a.B) * t)); }
        static Brush Solid(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }
        static Brush Solid(int v) { return Solid(Rgb(v)); }
        static Brush Down(Color a, Color b) { var g = new LinearGradientBrush(a, b, 90); g.Freeze(); return g; }
        static Pen Line(int v, double w) { var p = new Pen(Solid(v), w) { LineJoin = PenLineJoin.Round, StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round }; p.Freeze(); return p; }

        const int Ink = 0x09050B, Gold = 0xE2A63A, GoldLight = 0xFFDC7E, GoldDark = 0x8A5517, Marble = 0xE8DCC2, MarbleDark = 0xAE9C7C, Blood = 0xC4161F, BloodDark = 0x7C0B14;
        static readonly Pen Outline = Line(Ink, 2.5), Thin = Line(Ink, 1.5);
        static readonly Color[] Players = { Rgb(0xFF5A1F), Rgb(0x25D99A), Rgb(0x36A3FF), Rgb(0xC657FF) };
        static readonly double[] Braziers = { 66, 184, Wide - 184, Wide - 66 };

        static Geometry Path(string data) { var g = Geometry.Parse(data); g.Freeze(); return g; }
        static Geometry Shape(params Point[] p)
        {
            var g = new StreamGeometry();
            using (var c = g.Open()) { c.BeginFigure(p[0], true, true); for (var i = 1; i < p.Length; i++) c.LineTo(p[i], true, true); }
            g.Freeze();
            return g;
        }
        static Geometry Box(double x, double y, double w, double h) { return Shape(new Point(x, y), new Point(x + w, y), new Point(x + w, y + h), new Point(x, y + h)); }

        // Dibuja algo dos veces: tal cual, y como en un espejo del otro lado de la ventana.
        static void Twice(DrawingContext d, Action draw)
        {
            draw();
            d.PushTransform(new MatrixTransform(-1, 0, 0, 1, Wide, 0));
            draw();
            d.Pop();
        }

        // ---- Capas: lo quieto se dibuja una vez ----

        readonly VisualCollection layers;
        readonly DrawingVisual gate = new DrawingVisual(), glow = new DrawingVisual(), fires = new DrawingVisual();
        readonly DispatcherTimer clock = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(83) };
        readonly DateTime since = DateTime.UtcNow;

        public Scene()
        {
            layers = new VisualCollection(this);
            layers.Add(Still(DrawHall)); layers.Add(gate); layers.Add(Still(DrawPortal)); layers.Add(glow); layers.Add(fires); layers.Add(Still(DrawPanel));
            DrawMoving();
            clock.Tick += delegate { DrawFires(); }; // doce por segundo, como un dibujo animado, y casi no gasta
            // El fuego se queda quieto si en Windows se apagaron las animaciones, y mientras la ventana no se ve.
            IsVisibleChanged += delegate { if (IsVisible && SystemParameters.ClientAreaAnimation) clock.Start(); else clock.Stop(); };
        }

        static DrawingVisual Still(Action<DrawingContext> draw)
        {
            var visual = new DrawingVisual();
            using (var d = visual.RenderOpen()) draw(d);
            return visual;
        }
        protected override int VisualChildrenCount { get { return layers.Count; } }
        protected override Visual GetVisualChild(int index) { return layers[index]; }
        protected override Size MeasureOverride(Size available) { return new Size(Wide, High); }

        double Opened { get { return Math.Max(0, Math.Min(1, Open)); } }
        void DrawMoving()
        {
            using (var d = gate.RenderOpen()) DrawGate(d, Opened);
            using (var d = glow.RenderOpen()) for (var i = 0; i < Braziers.Length; i++) Glow(d, Braziers[i], Lit(i), Players[i]);
            DrawFires();
        }
        double Lit(int brazier) { return Math.Max(0, Math.Min(1, Opened * 4 - brazier)); }

        // ---- La sala ----

        static void DrawHall(DrawingContext d)
        {
            d.DrawRectangle(Down(Rgb(0x1C0B21), Rgb(0x4A0E20)), null, new Rect(0, 0, Wide, Floor));
            var random = new Random(11);
            for (var row = 0; row < 6; row++)
            {
                double y = -10 + row * 47;
                for (double x = -random.Next(10, 70); x < Wide;)
                {
                    double w = random.Next(72, 128);
                    var tone = random.Next(5);
                    d.DrawRectangle(tone == 0 ? Solid(Rgb(0x6B1A33, 90)) : tone == 1 ? Solid(Rgb(Ink, 80)) : null, Thin, new Rect(x, y, w, 47));
                    x += w;
                }
            }
            Twice(d, () => Curtain(d, 125));
            Twice(d, () => Column(d, 268));
            // El piso, en perspectiva hacia el porton.
            d.DrawRectangle(Down(Rgb(0x3B1026), Rgb(0x14070F)), Outline, new Rect(-5, Floor, Wide + 10, 40));
            for (var i = -14; i <= 14; i++) d.DrawLine(Thin, new Point(Middle + i * 52, Floor), new Point(Middle + i * 78, Rim + 6));
            d.DrawLine(Thin, new Point(0, Floor + 9), new Point(Wide, Floor + 9));
        }

        static void Curtain(DrawingContext d, double x)
        {
            const double w = 49, end = 176;
            d.DrawGeometry(Solid(Blood), Outline, Path(Data("M{0},-4 L{1},-4 L{1},{2} L{3},{4} L{0},{2} Z", x - w, x + w, end - 26, x, end)));
            foreach (var fold in new[] { -33.0, -9, 15, 37 }) // pliegues
                d.DrawGeometry(Solid(BloodDark), null, Shape(new Point(x + fold, -4), new Point(x + fold + 11, -4), new Point(x + fold + 6, end - 22 - Math.Abs(fold + 5) * 0.45), new Point(x + fold + 1, end - 34 - Math.Abs(fold) * 0.4)));
            var trim = Path(Data("M{0},{2} L{3},{4} L{1},{2} L{1},{5} L{3},{6} L{0},{5} Z", x - w, x + w, end - 26, x, end, end - 38, end - 12));
            d.DrawGeometry(Solid(Gold), Thin, trim);
            // Una llama bordada.
            d.DrawGeometry(Solid(Gold), Outline, Path(Data("M{0},112 C{1},100 {2},84 {3},76 C{4},62 {3},56 {0},40 C{5},58 {6},66 {5},80 C{7},76 {7},70 {8},64 C{9},88 {8},104 {0},112 Z",
                x, x - 25, x - 21, x - 10, x - 4, x + 9, x + 10, x + 14, x + 17, x + 27)));
        }

        static void Column(DrawingContext d, double x)
        {
            d.DrawRectangle(Solid(0x5A2140), Outline, new Rect(x - 25, 34, 50, Floor - 44));
            d.DrawRectangle(Solid(0x31102A), null, new Rect(x + 5, 35.5, 18.5, Floor - 47));
            foreach (var groove in new[] { -15.0, -5, 5, 15 }) d.DrawLine(Thin, new Point(x + groove, 36), new Point(x + groove, Floor - 12));
            d.DrawLine(Line(0x8E3B57, 2), new Point(x - 20.5, 40), new Point(x - 20.5, Floor - 16));
            d.DrawGeometry(Solid(GoldDark), Outline, Path(Data("M{0},14 L{1},14 L{2},36 L{3},36 Z", x - 40, x + 40, x + 26, x - 26)));
            d.DrawGeometry(Solid(Gold), null, Path(Data("M{0},15.5 L{1},15.5 L{2},34.5 L{3},34.5 Z", x - 37, x + 12, x + 4, x - 25)));
            d.DrawRectangle(Solid(Gold), Outline, new Rect(x - 44, 2, 88, 12));
            d.DrawRectangle(Solid(GoldLight), null, new Rect(x - 41, 4, 60, 3));
            d.DrawRectangle(Solid(GoldDark), Outline, new Rect(x - 32, Floor - 14, 64, 14));
            d.DrawRectangle(Solid(Gold), null, new Rect(x - 30, Floor - 12, 38, 4));
        }

        // ---- El porton ----

        const double Top = 82, HalfTop = 78, HalfBase = 88; // el hueco: mas ancho abajo, como las puertas griegas

        static void DrawGate(DrawingContext d, double open)
        {
            var glow = new RadialGradientBrush(Fade(Rgb(0xFF3A14), 0.10 + 0.40 * open), Fade(Rgb(0xFF1E1E), 0));
            d.DrawEllipse(glow, null, new Point(Middle, 190), 190 + 190 * open, 150 + 70 * open);
            // La alfombra, con la luz que sale.
            d.DrawGeometry(Solid(BloodDark), Outline, Shape(new Point(Middle - 62, Floor), new Point(Middle + 62, Floor), new Point(Middle + 96, Rim + 6), new Point(Middle - 96, Rim + 6)));
            d.DrawGeometry(Solid(Mix(Rgb(Blood), Rgb(0xFFB347), 0.75 * open)), null, Shape(new Point(Middle - 52, Floor + 1), new Point(Middle + 52, Floor + 1), new Point(Middle + 82, Rim + 6), new Point(Middle - 82, Rim + 6)));

            var hole = Shape(new Point(Middle - HalfTop, Top), new Point(Middle + HalfTop, Top), new Point(Middle + HalfBase, Floor), new Point(Middle - HalfBase, Floor));
            d.PushClip(hole);
            var inside = new RadialGradientBrush { Center = new Point(0.5, 0.78), GradientOrigin = new Point(0.5, 0.84), RadiusX = 0.95, RadiusY = 0.92 };
            foreach (var stop in new[] { new GradientStop(Rgb(0xFFF3BF), 0), new GradientStop(Rgb(0xFFC04A), 0.28), new GradientStop(Rgb(0xF2551B), 0.58), new GradientStop(Rgb(0x8E0D18), 1) }) inside.GradientStops.Add(stop);
            d.DrawRectangle(inside, null, new Rect(Middle - HalfBase, Top, HalfBase * 2, Floor - Top));
            for (var i = 0; i < 4; i++) Hero(d, Middle + (i - 1.5) * 35, Floor - (i == 1 || i == 2 ? 0 : 6), i == 1 || i == 2 ? 1.12 : 1, i);
            Half(d, -1, open);
            Half(d, 1, open);
            d.Pop();
        }

        // Alguien que espera del otro lado, a contraluz, y cada uno con su arma: espada, lanza, arco y escudo.
        static readonly Geometry Body = Path("M-2.5,-64 C-6,-65 -6.5,-72 -4.5,-74 L-8,-77 L-3.5,-77 L-3.5,-83 L0.5,-78 L5,-82 L4.5,-77 L9,-77 L5.5,-73.5 C6.5,-68 5,-65 2.5,-64 L3,-61 L9.5,-59 C13,-55 14,-47 15.5,-38 L12,-36 L8.5,-48 L6.5,-39 L9,-24 L11,0 L5.5,0 L3,-20 L0,-31 L-3,-20 L-6.5,0 L-12,0 L-9,-24 L-6.5,-39 L-8.5,-48 L-12,-36 L-15.5,-38 C-14,-47 -13,-55 -9.5,-59 L-3,-61 Z");
        static readonly Geometry[] Weapons = {
            Path("M14,-41 L17,-39 L6,-8 L2,-3 L3,-10 Z M11,-37 L20,-33 L19,-31 L10,-35 Z"),
            Path("M14,-78 L17,-90 L20,-78 L17.8,-75 L17.8,0 L16.2,0 L16.2,-75 Z"),
            Path("M13,-62 C27,-52 27,-24 13,-14 L14.5,-18 C22,-28 22,-48 14.5,-58 Z M13.6,-62 L14.4,-62 L14.4,-14 L13.6,-14 Z"),
            Path("M2,-40 A12.5,12.5 0 1 1 27,-40 A12.5,12.5 0 1 1 2,-40 Z") };
        static void Hero(DrawingContext d, double x, double y, double size, int player)
        {
            d.PushTransform(new MatrixTransform(player < 2 ? -size : size, 0, 0, size, x, y)); // las armas, hacia afuera
            var edge = new Pen(Solid(Players[player]), 3.4) { LineJoin = PenLineJoin.Round };
            foreach (var part in new[] { Weapons[player], Body }) d.DrawGeometry(null, edge, part);
            foreach (var part in new[] { Weapons[player], Body }) d.DrawGeometry(Solid(Ink), null, part);
            d.Pop();
        }

        // Una hoja que gira hacia adentro sobre su bisagra. u va de la bisagra al centro; v, de arriba a abajo.
        static void Half(DrawingContext d, int side, double open)
        {
            var angle = (0.015 + 0.985 * open) * 78 * Math.PI / 180; double h = Floor - Top, middle = Top + h / 2;
            Func<double, double, Point> at = (u, v) =>
            {
                var s = 1 / (1 + 0.42 * u * Math.Sin(angle));
                var hinge = HalfTop + (HalfBase - HalfTop) * v; // la bisagra sigue la inclinacion del marco
                return new Point(Middle + side * (hinge - u * Math.Cos(angle) * s * hinge), middle + (v - 0.5) * h * s);
            };
            Func<double, double, double, double, Geometry> quad = (u0, v0, u1, v1) => Shape(at(u0, v0), at(u1, v0), at(u1, v1), at(u0, v1));
            d.DrawGeometry(Solid(0x4A1626), Outline, quad(0, 0, 1, 1));
            foreach (var v in new[] { 0.05, 0.36, 0.67 })
            {
                d.DrawGeometry(Solid(GoldDark), Thin, quad(0.12, v, 0.88, v + 0.27));
                d.DrawGeometry(Solid(Gold), null, quad(0.12, v, 0.88, v + 0.02));
                d.DrawGeometry(Solid(0x2A0B18), Thin, quad(0.2, v + 0.035, 0.8, v + 0.235));
                // Un rombo por panel.
                d.DrawGeometry(Solid(Gold), Thin, Shape(at(0.5, v + 0.065), at(0.68, v + 0.135), at(0.5, v + 0.205), at(0.32, v + 0.135)));
            }
            d.DrawGeometry(Solid(GoldLight), Outline, new EllipseGeometry(at(0.93, 0.52), 4.5, 5.5));
            // El canto recibe la luz de adentro.
            d.DrawGeometry(null, new Pen(Solid(Mix(Rgb(0xFF5A1F), Rgb(0xFFE9A8), open)), 2.5), Shape(at(1, 0), at(1, 1)));
        }

        static void DrawPortal(DrawingContext d)
        {
            // El marco de marmol, con el hueco recortado.
            var frame = Geometry.Combine(Shape(new Point(Middle - 104, Top - 20), new Point(Middle + 104, Top - 20), new Point(Middle + 117, Floor), new Point(Middle - 117, Floor)),
                Shape(new Point(Middle - HalfTop, Top), new Point(Middle + HalfTop, Top), new Point(Middle + HalfBase, Floor), new Point(Middle - HalfBase, Floor)), GeometryCombineMode.Exclude, null);
            d.DrawGeometry(Solid(Marble), Outline, frame);
            d.DrawGeometry(Solid(MarbleDark), null, Shape(new Point(Middle + HalfTop + 12, Top), new Point(Middle + 102, Top - 18), new Point(Middle + 115, Floor - 1.5), new Point(Middle + HalfBase + 15, Floor - 1.5)));
            foreach (var crack in new[] { "M343,120 L352,126 L349,134 L356,140", "M341,204 L350,200 L354,208", "M549,176 L558,182 L556,192", "M338,232 L345,238" }) d.DrawGeometry(null, Thin, Path(crack));
            // El dintel, y arriba la calavera entre laureles.
            d.DrawRectangle(Solid(GoldDark), Outline, new Rect(Middle - 130, Top - 34, 260, 18));
            d.DrawRectangle(Solid(Gold), null, new Rect(Middle - 128, Top - 32, 256, 7));
            d.DrawRectangle(Solid(GoldLight), null, new Rect(Middle - 128, Top - 32, 150, 2.5));
            Twice(d, () =>
            {
                for (var i = 0; i < 5; i++) { Leaf(d, 414 - i * 15, 42 - i * 1.5, 196 + i * 5, 27, 11); Leaf(d, 412 - i * 15, 46 - i * 1.5, 158 - i * 4, 24, 10); }
            });
            Skull(d, Middle, 40);
        }

        static void Skull(DrawingContext d, double x, double y)
        {
            d.PushTransform(new TranslateTransform(x, y));
            d.DrawGeometry(Solid(MarbleDark), Outline, Path("M-17,14 L-15,31 C-8,36 8,36 15,31 L17,14 Z"));
            d.DrawGeometry(Solid(Marble), Outline, Path("M-31,-4 C-33,-37 33,-37 31,-4 C32,6 27,9 22,13 L20,21 C10,26 -10,26 -20,21 L-22,13 C-27,9 -32,6 -31,-4 Z"));
            d.DrawGeometry(Solid(MarbleDark), null, Path("M14,-26 C29,-20 30,-8 29.5,-4 C30,5 26,8 20.5,12 L18.5,20 C14,22 10,22.6 8,23 C16,10 24,-8 14,-26 Z"));
            foreach (var side in new[] { -1, 1 })
            {
                d.PushTransform(new ScaleTransform(side, 1));
                d.DrawGeometry(Solid(Ink), null, Path("M4,1 C5,-7 14,-12 22,-9 C25,-2 21,9 13,9 C7,9 4,6 4,1 Z"));
                d.DrawEllipse(Solid(0xFF4A1C), null, new Point(13, 0), 3.4, 3.4);
                d.DrawEllipse(Solid(0xFFE9A8), null, new Point(13, 0), 1.5, 1.5);
                d.Pop();
            }
            d.DrawGeometry(Solid(Ink), null, Path("M0,6 L-4.5,15 L-1,14 L0,15.5 L1,14 L4.5,15 Z"));
            foreach (var tooth in new[] { -12.0, -6, 0, 6, 12 }) d.DrawLine(Thin, new Point(tooth, 20), new Point(tooth * 0.9, 32));
            d.DrawLine(Line(Ink, 2), new Point(-17, 25.5), new Point(17, 25.5));
            d.DrawGeometry(null, Thin, Path("M-12,-28 L-8,-21 L-12,-17 L-9,-12"));
            d.Pop();
        }

        // Una hoja de laurel desde ese punto hacia ese angulo: mitad clara y mitad oscura.
        static void Leaf(DrawingContext d, double x, double y, double angle, double length, double width)
        {
            var turn = new MatrixTransform(Matrix.Identity); var m = Matrix.Identity;
            m.Rotate(angle); m.Translate(x, y); turn.Matrix = m;
            d.PushTransform(turn);
            var whole = Path(Data("M0,0 C{0},{1} {2},{1} {3},0 C{2},{4} {0},{4} 0,0 Z", length * 0.25, -width * 0.78, length * 0.68, length, width * 0.78));
            d.DrawGeometry(Solid(Blood), Outline, whole);
            d.DrawGeometry(Solid(BloodDark), null, Path(Data("M1.5,0 C{0},{1} {2},{1} {3},0 Z", length * 0.25, width * 0.62, length * 0.68, length - 2)));
            d.DrawLine(Line(0xF0555A, 1.2), new Point(length * 0.28, -width * 0.24), new Point(length * 0.66, -width * 0.2));
            d.Pop();
        }

        // ---- El fuego ----

        void DrawFires()
        {
            var time = clock.IsEnabled ? (DateTime.UtcNow - since).TotalSeconds : 1.3;
            using (var d = fires.RenderOpen())
                for (var i = 0; i < Braziers.Length; i++) Brazier(d, Braziers[i], Lit(i), Players[i], time + i * 7.3);
        }

        // lit: 0, brasas rojas como en la entrada; 1, el fuego de ese jugador.
        static Color Fire(Color own, double lit) { return Mix(Rgb(0xD9301A), own, lit); }
        static void Glow(DrawingContext d, double x, double lit, Color own)
        {
            var color = Fire(own, lit);
            d.DrawEllipse(new RadialGradientBrush(Fade(color, 0.32 + 0.12 * lit), Fade(color, 0)), null, new Point(x, 174 - 20 * lit), 78 + 46 * lit, 84 + 40 * lit);
        }

        static void Brazier(DrawingContext d, double x, double lit, Color own, double time)
        {
            const double rim = 192;
            var color = Fire(own, lit); double width = 40 + 12 * lit, height = 44 + 50 * lit;
            var flicker = 1 + 0.06 * Math.Sin(time * 9.1) + 0.04 * Math.Sin(time * 14.7);

            foreach (var side in new[] { -1, 1 }) // el tripode
                d.DrawGeometry(Solid(GoldDark), Outline, Shape(new Point(x + side * 13, rim + 20), new Point(x + side * 20, rim + 18), new Point(x + side * 28, Floor + 12), new Point(x + side * 21, Floor + 12)));
            d.DrawRectangle(Solid(Gold), Outline, new Rect(x - 3.5, rim + 20, 7, Floor - rim - 10));
            d.DrawRectangle(Solid(GoldDark), Thin, new Rect(x - 20, rim + 46, 40, 5));

            Flame(d, x, rim + 4, width, height * flicker, time, Solid(Mix(color, Rgb(Ink), 0.15)), Outline);
            Flame(d, x, rim + 4, width * 0.72, height * 0.7 * flicker, time * 1.13 + 2, Solid(Mix(color, Rgb(0xFFD46B), 0.45 - 0.15 * lit)), null);
            Flame(d, x, rim + 4, width * 0.4, height * 0.42 * flicker, time * 1.3 + 5, Solid(Mix(color, Rgb(0xFFFFFF), 0.8)), null);
            for (var k = 0; k < 5; k++) // chispas
            {
                var life = time * (0.28 + 0.05 * k) + k * 0.37; life -= Math.Floor(life);
                var size = 2.4 * (1 - life) * (0.35 + 0.65 * lit);
                d.DrawRectangle(Solid(Fade(Mix(color, Rgb(0xFFE9A8), 0.5), 1 - life)), null, new Rect(x + Math.Sin(time * 1.7 + k * 2.4) * (8 + 14 * life) + (k - 2) * 5, rim - height * 0.5 - life * (46 + 40 * lit), size, size));
            }

            d.DrawGeometry(Solid(GoldDark), Outline, Path(Data("M{0},192 L{1},192 C{2},214 {3},220 {4},220 C{5},220 {6},214 {0},192 Z", x - 34, x + 34, x + 28, x + 14, x, x - 14, x - 28)));
            d.DrawGeometry(Solid(Gold), null, Path(Data("M{0},194 L{1},194 C{2},208 {3},216 {4},218 C{5},214 {6},208 {0},194 Z", x - 30, x + 8, x + 4, x - 1, x - 7, x - 18, x - 25)));
            d.DrawRectangle(Solid(Gold), Outline, new Rect(x - 38, rim - 5, 76, 8));
            d.DrawRectangle(Solid(GoldLight), null, new Rect(x - 36, rim - 3.5, 46, 2.5));
        }

        // Tres lenguas que se mueven cada una a su ritmo.
        static void Flame(DrawingContext d, double x, double y, double w, double h, double time, Brush fill, Pen pen)
        {
            Func<double, double, double> sway = (speed, phase) => Math.Sin(time * speed + phase);
            Func<double, double, Point> at = (u, v) => new Point(x + u * w + v * v * w * 0.1 * sway(3.1, v * 2.2), y - v * h);
            double left = 0.6 + 0.08 * sway(5.3, 1), middle = 1 + 0.06 * sway(4.1, 0), right = 0.72 + 0.09 * sway(6.2, 3);
            var g = new StreamGeometry();
            using (var c = g.Open())
            {
                c.BeginFigure(at(-0.5, 0), true, true);
                c.BezierTo(at(-0.66, 0.3), at(-0.46, 0.4), at(-0.42 + 0.03 * sway(4.4, 2), left), true, true);
                c.BezierTo(at(-0.3, 0.5), at(-0.24, 0.42), at(-0.17, 0.44), true, true);
                c.BezierTo(at(-0.2, 0.66), at(-0.06, 0.78), at(0.02 + 0.05 * sway(3.7, 1), middle), true, true);
                c.BezierTo(at(0.18, 0.78), at(0.15, 0.6), at(0.17, 0.46), true, true);
                c.BezierTo(at(0.26, 0.46), at(0.3, 0.56), at(0.4 + 0.04 * sway(5.1, 4), right), true, true);
                c.BezierTo(at(0.48, 0.46), at(0.64, 0.3), at(0.5, 0), true, true);
                c.BezierTo(at(0.3, -0.1), at(-0.3, -0.1), at(-0.5, 0), true, true);
            }
            g.Freeze();
            d.DrawGeometry(fill, pen, g);
        }

        // ---- El panel del texto, con su marco ----

        static void DrawPanel(DrawingContext d)
        {
            d.DrawRectangle(Down(Rgb(0x2B2530), Rgb(0x1A151E)), Outline, new Rect(-4, Rim, Wide + 8, High - Rim + 8));
            foreach (var crack in new[] { "M212,312 L228,342 L222,368 L240,398 L236,420", "M690,560 L676,520 L688,492 L672,462", "M828,330 L806,352 L812,376", "M120,560 L134,532 L128,512" })
                d.DrawGeometry(null, Line(0x120E16, 2), Path(crack));
            // Los costados y el borde de abajo.
            Twice(d, () => { Rail(d, new Rect(9, Rim + 8, 13, High - Rim - 17), false); });
            Rail(d, new Rect(9, High - 21, Wide - 18, 13), true);
            // El borde de arriba: marmol con una greca entre dos molduras de oro.
            d.DrawRectangle(Solid(Marble), Outline, new Rect(-4, Rim, Wide + 8, 22));
            d.DrawRectangle(Solid(MarbleDark), null, new Rect(0, Rim + 14, Wide, 5));
            d.DrawGeometry(null, Line(Ink, 1.8), Greek);
            d.DrawRectangle(Solid(Gold), Outline, new Rect(-4, Rim - 7, Wide + 8, 7));
            d.DrawRectangle(Solid(GoldLight), null, new Rect(0, Rim - 5.5, Wide, 2));
            d.DrawRectangle(Solid(GoldDark), Outline, new Rect(-4, Rim + 20, Wide + 8, 5));
            Twice(d, () =>
            {
                for (var i = 6; i >= 0; i--) { var size = 34 - i * 1.6; Leaf(d, 25 + i * 0.6, Rim + 26 + i * 18, 128 + i * 2, size, 14); Leaf(d, 23 + i * 0.6, Rim + 26 + i * 18, 52 - i * 2, size, 14); }
                // La voluta de la esquina.
                d.DrawEllipse(Solid(Gold), Outline, new Point(25, Rim + 7), 22, 22);
                d.DrawGeometry(null, Line(Ink, 2.5), Path(Data("M{0},{1} C{2},{3} {4},{3} {4},{5} C{4},{6} {7},{6} {7},{5} C{7},{8} {9},{8} {9},{5}", 42, Rim + 10, 40, Rim - 9, 11, Rim + 7, Rim + 23, 35, Rim - 2, 20)));
                d.DrawEllipse(Solid(GoldLight), null, new Point(18, Rim - 4), 3.5, 2.5);
            });
        }

        static void Rail(DrawingContext d, Rect r, bool flat)
        {
            d.DrawRectangle(Solid(Gold), Outline, r);
            var marble = flat ? new Rect(r.X, r.Y + 3.5, r.Width, r.Height - 7) : new Rect(r.X + 3.5, r.Y, r.Width - 7, r.Height);
            d.DrawRectangle(Solid(Marble), Thin, marble);
        }

        static readonly Geometry Greek = MakeGreek();
        static Geometry MakeGreek()
        {
            var g = new StreamGeometry(); const double u = 3.1, top = Rim + 3.5;
            using (var c = g.Open())
                for (double x = 62; x < Wide - 70; x += 7 * u)
                {
                    c.BeginFigure(new Point(x, top + 4.4 * u), false, false);
                    foreach (var p in new[] { new Point(0, 0), new Point(5, 0), new Point(5, 3), new Point(2, 3), new Point(2, 1.6), new Point(3.2, 1.6) }) c.LineTo(new Point(x + p.X * u, top + p.Y * u), true, false);
                    c.BeginFigure(new Point(x, top + 4.4 * u), false, false); c.LineTo(new Point(x + 7 * u, top + 4.4 * u), true, false);
                }
            g.Freeze();
            return g;
        }

        // Los numeros de un dibujo siempre con punto, aunque Windows use coma.
        static string Data(string format, params object[] values) { return string.Format(System.Globalization.CultureInfo.InvariantCulture, format, values); }
    }
}
