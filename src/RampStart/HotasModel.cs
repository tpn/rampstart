using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Media3D;
using System.Xml;
using System.Xml.Linq;

namespace RampStart
{
    // Read the numeric meshes from local TARGET device diagrams as data. No XAML
    // loader, CLR type resolution, resources from disk, or markup extensions run.
    internal sealed class HotasModel
    {
        private static readonly XNamespace Wpf = "http://schemas.microsoft.com/winfx/2006/xaml/presentation";
        private static readonly XNamespace X = "http://schemas.microsoft.com/winfx/2006/xaml";
        private static readonly HashSet<string> Elements = new HashSet<string>
        {
            "Grid", "Grid.Resources", "Viewport3D", "Viewport3D.Camera", "PerspectiveCamera",
            "ModelVisual3D", "ModelVisual3D.Content", "GeometryModel3D", "GeometryModel3D.Geometry",
            "GeometryModel3D.Material", "MeshGeometry3D", "GeometryModel3D.Transform", "Transform3DGroup",
            "TranslateTransform3D", "ScaleTransform3D", "RotateTransform3D", "RotateTransform3D.Rotation",
            "AxisAngleRotation3D", "MaterialGroup", "DiffuseMaterial", "EmissiveMaterial", "SpecularMaterial",
            "DirectionalLight", "AmbientLight"
        };
        private readonly Dictionary<string, ModelVisual3D> named = new Dictionary<string, ModelVisual3D>();
        private readonly Dictionary<string, Material> materials = new Dictionary<string, Material>();
        public Viewport3D Viewport { get; } = new Viewport3D();
        public ModelVisual3D Game { get; private set; }
        public ModelVisual3D Find(string name) => named.TryGetValue(name, out var value) ? value : null;

        public static HotasModel Load(string folder, string deviceId)
        {
            if (string.IsNullOrWhiteSpace(folder) || !Directory.Exists(folder))
                throw new DirectoryNotFoundException("Choose the DevCfg folder from your TARGET installation to display a model.");
            var files = Directory.GetFiles(folder, "*PID_" + deviceId + "*.xaml");
            if (files.Length != 1)
                throw new InvalidDataException("Expected one local TARGET model for device " + deviceId + ".");
            var settings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null,
                IgnoreComments = true, MaxCharactersInDocument = 24 * 1024 * 1024
            };
            using (var file = File.OpenRead(files[0]))
            using (var reader = XmlReader.Create(file, settings))
            {
                var document = XDocument.Load(reader);
                var root = document.Root;
                if (root?.Name != Wpf + "Grid")
                    throw new InvalidDataException("Unsupported device diagram.");
                foreach (var element in root.DescendantsAndSelf())
                {
                    if (element.Name.Namespace != Wpf || !Elements.Contains(element.Name.LocalName))
                        throw new InvalidDataException("This device diagram uses an unsupported element.");
                }
                var result = new HotasModel();
                result.ReadScene(root);
                return result;
            }
        }

        private void ReadScene(XElement root)
        {
            foreach (var material in root.Element(Wpf + "Grid.Resources")?.Elements() ?? Enumerable.Empty<XElement>())
            {
                var key = (string)material.Attribute(X + "Key");
                if (key == null || materials.ContainsKey(key))
                    throw new InvalidDataException("Invalid material name in device diagram.");
                materials.Add(key, ReadMaterial(material));
            }
            var view = root.Element(Wpf + "Viewport3D");
            if (view == null) throw new InvalidDataException("The device diagram has no 3D view.");
            foreach (var element in view.Elements(Wpf + "ModelVisual3D"))
                Viewport.Children.Add(ReadVisual(element, 0));
            Game = Find("Game");
            if (Game == null || VisualTreeHelper.GetDescendantBounds(Game).IsEmpty)
                throw new InvalidDataException("The device model is empty.");
        }

        private ModelVisual3D ReadVisual(XElement element, int depth)
        {
            if (depth > 48) throw new InvalidDataException("The device model exceeds the supported nesting depth.");
            var visual = new ModelVisual3D();
            var name = (string)element.Attribute(X + "Name");
            if (name != null) named.Add(name, visual);
            foreach (var child in element.Elements())
            {
                if (child.Name == Wpf + "ModelVisual3D")
                    visual.Children.Add(ReadVisual(child, depth + 1));
                else if (child.Name == Wpf + "ModelVisual3D.Content")
                {
                    var content = child.Elements().Single();
                    switch (content.Name.LocalName)
                    {
                        case "GeometryModel3D": visual.Content = ReadGeometry(content); break;
                        case "AmbientLight": visual.Content = new AmbientLight(ColorOf(content, "Color")); break;
                        case "DirectionalLight":
                            visual.Content = new DirectionalLight(content.Attribute("Color") == null ? Colors.White : ColorOf(content, "Color"),
                                Vector3D.Parse(Required(content, "Direction")));
                            break;
                        default: throw new InvalidDataException("Unsupported device model content.");
                    }
                }
            }
            return visual;
        }

        private GeometryModel3D ReadGeometry(XElement element)
        {
            var data = element.Element(Wpf + "GeometryModel3D.Geometry")?.Element(Wpf + "MeshGeometry3D");
            if (data == null) throw new InvalidDataException("The device model is missing mesh data.");
            var mesh = new MeshGeometry3D
            {
                Positions = Point3DCollection.Parse(Required(data, "Positions")),
                TriangleIndices = Int32Collection.Parse(Required(data, "TriangleIndices"))
            };
            if (mesh.Positions.Count == 0 || mesh.TriangleIndices.Count % 3 != 0 ||
                mesh.Positions.Any(p => !Finite(p.X) || !Finite(p.Y) || !Finite(p.Z)) ||
                mesh.TriangleIndices.Any(i => i < 0 || i >= mesh.Positions.Count))
                throw new InvalidDataException("The device model contains invalid triangle data.");
            if (data.Attribute("Normals") != null)
                mesh.Normals = Vector3DCollection.Parse(Required(data, "Normals"));
            mesh.Freeze();
            var geometry = new GeometryModel3D { Geometry = mesh };
            var inline = element.Element(Wpf + "GeometryModel3D.Material")?.Elements().Single();
            geometry.Material = inline == null ? ReferencedMaterial(element, "Material") : ReadMaterial(inline);
            geometry.BackMaterial = ReferencedMaterial(element, "BackMaterial");
            var transform = element.Element(Wpf + "GeometryModel3D.Transform")?.Elements().Single();
            if (transform != null) geometry.Transform = ReadTransform(transform);
            return geometry;
        }

        private Material ReferencedMaterial(XElement element, string attribute)
        {
            var reference = (string)element.Attribute(attribute);
            if (reference == null) return null;
            const string prefix = "{StaticResource ";
            if (reference.StartsWith(prefix, StringComparison.Ordinal) && reference.EndsWith("}", StringComparison.Ordinal) &&
                materials.TryGetValue(reference.Substring(prefix.Length, reference.Length - prefix.Length - 1), out var material))
                return material;
            throw new InvalidDataException("Unknown device material reference.");
        }

        private static Material ReadMaterial(XElement element)
        {
            if (element.Name == Wpf + "MaterialGroup")
            {
                var group = new MaterialGroup();
                foreach (var child in element.Elements())
                {
                    if (child.Name == Wpf + "MaterialGroup") throw new InvalidDataException("Nested material groups are unsupported.");
                    group.Children.Add(ReadMaterial(child));
                }
                group.Freeze();
                return group;
            }
            var brush = element.Attribute("Brush") == null ? null : new SolidColorBrush(ColorOf(element, "Brush"));
            var color = element.Attribute("Color") == null ? Colors.White : ColorOf(element, "Color");
            Material material;
            switch (element.Name.LocalName)
            {
                case "DiffuseMaterial":
                    material = new DiffuseMaterial(brush) { Color = color, AmbientColor = element.Attribute("AmbientColor") == null ? Colors.White : ColorOf(element, "AmbientColor") }; break;
                case "EmissiveMaterial": material = new EmissiveMaterial(brush) { Color = color }; break;
                case "SpecularMaterial": material = new SpecularMaterial(brush, element.Attribute("SpecularPower") == null ? 40 : Number(element, "SpecularPower")) { Color = color }; break;
                default: throw new InvalidDataException("Unsupported device material.");
            }
            material.Freeze();
            return material;
        }

        private static Transform3D ReadTransform(XElement element)
        {
            if (element.Name != Wpf + "Transform3DGroup") throw new InvalidDataException("Unsupported geometry transform.");
            var group = new Transform3DGroup();
            foreach (var child in element.Elements())
            {
                switch (child.Name.LocalName)
                {
                    case "TranslateTransform3D":
                        group.Children.Add(new TranslateTransform3D(Number(child,"OffsetX"), Number(child,"OffsetY"), Number(child,"OffsetZ"))); break;
                    case "ScaleTransform3D":
                        group.Children.Add(new ScaleTransform3D(Number(child,"ScaleX"), Number(child,"ScaleY"), Number(child,"ScaleZ"))); break;
                    case "RotateTransform3D":
                        var axis = child.Element(Wpf + "RotateTransform3D.Rotation")?.Element(Wpf + "AxisAngleRotation3D");
                        if (axis == null) throw new InvalidDataException("Unsupported device rotation.");
                        group.Children.Add(new RotateTransform3D(new AxisAngleRotation3D(Vector3D.Parse(Required(axis, "Axis")), Number(axis, "Angle")))); break;
                    default: throw new InvalidDataException("Unsupported device geometry transform.");
                }
            }
            group.Freeze();
            return group;
        }

        private static bool Finite(double n) => !double.IsNaN(n) && !double.IsInfinity(n);
        private static double Number(XElement e, string name)
        {
            double n = double.Parse(Required(e, name), CultureInfo.InvariantCulture);
            if (!Finite(n)) throw new InvalidDataException("Invalid numeric value in device model.");
            return n;
        }
        private static string Required(XElement e, string name) =>
            (string)e.Attribute(name) ?? throw new InvalidDataException("Missing " + name + " in device model.");
        private static Color ColorOf(XElement e, string name)
        {
            string text = Required(e, name);
            switch (text)
            {
                case "Black": return Colors.Black;
                case "Gray": return Colors.Gray;
                case "Red": return Colors.Red;
                case "White": return Colors.White;
                case "Yellow": return Colors.Yellow;
            }
            if (text.StartsWith("sc#", StringComparison.Ordinal))
            {
                var values = text.Substring(3).Split(',').Select(v =>
                    float.Parse(v, NumberStyles.Float, CultureInfo.InvariantCulture)).ToArray();
                if (values.Length != 4 || values.Any(v => !Finite(v)))
                    throw new InvalidDataException("Invalid scRGB color in device model.");
                return Color.FromScRgb(values[0], values[1], values[2], values[3]);
            }
            if (!text.StartsWith("#") || (text.Length != 7 && text.Length != 9) ||
                !uint.TryParse(text.Substring(1), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out var argb))
                throw new InvalidDataException("Expected a literal color in the device model.");
            return Color.FromArgb(text.Length == 7 ? (byte)255 : (byte)(argb >> 24),
                (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb);
        }
    }
}
