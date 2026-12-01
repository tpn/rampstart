using System;
using System.Collections.Generic;
using System.IO;
using Path = System.IO.Path;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Media3D;
using System.Windows.Shapes;

namespace RampStart
{
    public sealed class HotasWindow : StyledWindow
    {
        System.Collections.Generic.List<HotasControl>[] devices;
        string aircraftTitle="BMS F-16";
        readonly string modelDir;
        readonly ListBox list=new ListBox {Background=Brushes.Transparent,BorderThickness=new Thickness(0)};
        readonly Grid scene=new Grid {ClipToBounds=true,Background=new SolidColorBrush(Color.FromRgb(26,40,52))};
        readonly Canvas overlay=new Canvas {IsHitTestVisible=false};
        readonly TextBlock detail=new TextBlock {FontSize=15,TextWrapping=TextWrapping.Wrap,Foreground=Brushes.White};
        readonly Dictionary<int,HotasModel> cache=new Dictionary<int,HotasModel>();
        readonly WrapPanel rotation=new WrapPanel();
        readonly Dictionary<GeometryModel3D,Material> originals=new Dictionary<GeometryModel3D,Material>();
        HotasModel model;
        ModelVisual3D target;
        Point3D center;
        double radius, angle, elevation;
        int device;
        readonly string[] titles={"Warthog stick","Viper throttle","Viper panel"};
        readonly string[] identifiers={"0402","0412","0413"};

        public HotasWindow(string falconRoot,string dcsSavedGames,string modelDirectory,bool dcs)
            : this(falconRoot,dcsSavedGames,modelDirectory,dcs,null) { }

        public HotasWindow(string falconRoot,string dcsSavedGames,string modelDirectory,bool dcs,string targetProfile) {
            Title="BMS F-16 · HOTAS diagrams"; Width=1080;Height=800;MinWidth=760;MinHeight=600;
            if(!dcs)devices=new HotasProfile(falconRoot,targetProfile).Devices;
            modelDir=modelDirectory;
            var shell=new DockPanel{Margin=new Thickness(22)};Content=shell;
            var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);shell.Children.Add(top);
            top.Children.Add(Txt(dcs?"DCS controls":"F-16 controls",28));
            ComboBox aircraftPicker=null;
            if(dcs){
                if(string.IsNullOrWhiteSpace(dcsSavedGames))throw new InvalidDataException("Choose the DCS Saved Games folder.");
                var aircraft=DcsHotasProfile.Aircraft(Path.Combine(dcsSavedGames,"Config","Input"));
                if(aircraft.Length==0)throw new InvalidDataException("No saved Warthog or Viper TQS aircraft profiles found in "+dcsSavedGames);
                aircraftPicker=new ComboBox{ItemsSource=aircraft.Select(Path.GetFileName).ToArray(),SelectedIndex=0,
                    Width=230,HorizontalAlignment=HorizontalAlignment.Left,Margin=new Thickness(0,0,0,10)};
                System.Windows.Automation.AutomationProperties.SetName(aircraftPicker,"DCS aircraft profile");
                top.Children.Add(aircraftPicker);
                aircraftTitle="DCS "+Path.GetFileName(aircraft[0]);
                devices=DcsHotasProfile.Load(aircraft[0],dcsSavedGames,targetProfile);
                aircraftPicker.SelectionChanged+=(s,e)=>{
                    int index=aircraftPicker.SelectedIndex;
                    if(index<0)return;
                    try {
                        devices=DcsHotasProfile.Load(aircraft[index],dcsSavedGames,targetProfile);
                        aircraftTitle="DCS "+Path.GetFileName(aircraft[index]);
                        LoadDevice(device);
                    } catch(Exception ex){MessageBox.Show(ex.Message,"DCS HOTAS diagrams");Close();}
                };
            }
            var tabs=new WrapPanel();top.Children.Add(tabs);
            for(int i=0;i<titles.Length;i++){int index=i;tabs.Children.Add(Btn(titles[i],()=>LoadDevice(index)));}
            var body=new Grid();shell.Children.Add(body);
            body.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(2,GridUnitType.Star)});
            body.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(3,GridUnitType.Star)});
            var rowTemplate=new ControlTemplate(typeof(ListBoxItem));
            var presenter=new FrameworkElementFactory(typeof(Border));
            presenter.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Control.BackgroundProperty));
            presenter.AppendChild(new FrameworkElementFactory(typeof(ContentPresenter)));
            rowTemplate.VisualTree=presenter;
            var selected=new Trigger{Property=ListBoxItem.IsSelectedProperty,Value=true};
            selected.Setters.Add(new Setter(Control.BackgroundProperty,new SolidColorBrush(Color.FromRgb(40,67,82))));
            rowTemplate.Triggers.Add(selected);
            list.ItemContainerStyle=new Style(typeof(ListBoxItem));
            list.ItemContainerStyle.Setters.Add(new Setter(Control.TemplateProperty,rowTemplate));
            list.Resources[SystemColors.HighlightBrushKey]=new SolidColorBrush(Color.FromRgb(40,67,82));
            body.Children.Add(list);list.SelectionChanged+=(s,e)=>SelectControl();
            list.SetValue(ScrollViewer.HorizontalScrollBarVisibilityProperty,ScrollBarVisibility.Disabled);
            var right=new DockPanel{Margin=new Thickness(18,0,0,0)};Grid.SetColumn(right,1);body.Children.Add(right);
            var bottom=new StackPanel{Margin=new Thickness(0,12,0,0)};DockPanel.SetDock(bottom,Dock.Bottom);right.Children.Add(bottom);
            bottom.Children.Add(rotation);
            rotation.Children.Add(Btn("Rotate left",()=>Rotate(-45)));rotation.Children.Add(Btn("Rotate right",()=>Rotate(45)));
            bottom.Children.Add(detail);right.Children.Add(scene);
            scene.SizeChanged+=(s,e)=>UpdateCamera();
            LoadDevice(0);
        }
        void LoadDevice(int index) {
            RestoreMaterials();
            device=index;target=null;model=null;
            scene.Children.Clear();overlay.Children.Clear();
            try {
                if(!cache.TryGetValue(index,out model)) {
                    model=HotasModel.Load(modelDir,identifiers[index]);
                    cache.Add(index,model);
                }
                scene.Children.Add(model.Viewport);scene.Children.Add(overlay);
                var bounds=VisualTreeHelper.GetDescendantBounds(model.Game);
                center=Middle(bounds);radius=Math.Max(bounds.SizeX,Math.Max(bounds.SizeY,bounds.SizeZ));
            } catch(Exception ex) {
                model=null;
                var note=Txt("3D view unavailable. "+ex.Message);
                note.Margin=new Thickness(18);note.VerticalAlignment=VerticalAlignment.Center;
                scene.Children.Add(note);
            }
            rotation.IsEnabled=model!=null;
            list.Items.Clear();
            foreach(var item in devices[index]) {
                var stack=new StackPanel{Margin=new Thickness(6,4,4,5)};
                stack.Children.Add(new TextBlock{Text=item.Name,FontSize=15,Foreground=Brushes.White,FontWeight=FontWeights.SemiBold});
                stack.Children.Add(new TextBlock{Text=item.Description,TextWrapping=TextWrapping.Wrap,Foreground=Brushes.LightSteelBlue});
                var row=new ListBoxItem{Content=stack,Tag=item};
                row.SetValue(System.Windows.Automation.AutomationProperties.NameProperty,item.Name);
                list.Items.Add(row);
            }
            list.SelectedIndex=0;
            if(list.Items.Count==0)detail.Text="No saved bindings for this device.";
            Title=aircraftTitle+" · "+titles[index];
        }
        void RestoreMaterials() {
            foreach(var entry in originals)entry.Key.Material=entry.Value;
            originals.Clear();
        }
        static Point3D Middle(Rect3D b)=>new Point3D(b.X+b.SizeX/2,b.Y+b.SizeY/2,b.Z+b.SizeZ/2);
        void SelectControl() {
            if(!(list.SelectedItem is ListBoxItem row))return;
            var item=(HotasControl)row.Tag;
            detail.Text=item.Name+"\n"+item.Description;
            RestoreMaterials();
            if(model==null)return;
            target=model.Find(item.Model);
            if(target!=null) Highlight(target);
            var delta=target==null?new Vector3D(0,0,1):Middle(VisualTreeHelper.GetDescendantBounds(target))-center;
            angle=Math.Atan2(delta.X,delta.Z);
            elevation=device==2?1.23:0.32;
            UpdateCamera();
        }
        void Highlight(ModelVisual3D visual) {
            if(visual.Content is GeometryModel3D geometry) {
                originals.Add(geometry,geometry.Material);
                geometry.Material=new DiffuseMaterial(Brushes.Turquoise);
            }
            foreach(var child in visual.Children.OfType<ModelVisual3D>())Highlight(child);
        }
        void Rotate(double degrees){angle+=degrees*Math.PI/180;UpdateCamera();}
        void UpdateCamera() {
            if(model==null || scene.ActualHeight<=0 || scene.ActualWidth<=0)return;
            var view=model.Viewport;
            var outward=new Vector3D(Math.Sin(angle)*Math.Cos(elevation),Math.Sin(elevation),Math.Cos(angle)*Math.Cos(elevation));
            double aspect=scene.ActualWidth/scene.ActualHeight;
            view.Camera=new OrthographicCamera(center+outward*radius*3,-outward,new Vector3D(0,1,0),radius*1.35*Math.Max(1,aspect)){FarPlaneDistance=radius*8};
            overlay.Children.Clear();
            if(target==null || list.SelectedItem==null)return;

            var local=Middle(VisualTreeHelper.GetDescendantBounds(target));
            var right=Vector3D.CrossProduct(new Vector3D(0,1,0),outward);
            right.Normalize();
            var up=Vector3D.CrossProduct(outward,right);
            var offset=target.TransformToAncestor(model.Game).Transform(local)-center;
            double scale=scene.ActualWidth/((OrthographicCamera)view.Camera).Width;
            var point=new Point(scene.ActualWidth/2+scale*Vector3D.DotProduct(offset,right),
                scene.ActualHeight/2-scale*Vector3D.DotProduct(offset,up));
            var name=((HotasControl)((ListBoxItem)list.SelectedItem).Tag).Name;
            var tag=new Border{Child=new TextBlock{Text=name,Foreground=Brushes.White,FontWeight=FontWeights.SemiBold},Background=Brushes.DarkSlateGray,CornerRadius=new CornerRadius(4),Padding=new Thickness(9,5,9,5)};
            tag.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
            double x=Math.Max(4,Math.Min(scene.ActualWidth-tag.DesiredSize.Width-4,point.X-tag.DesiredSize.Width/2));
            double y=point.Y>scene.ActualHeight/2?16:scene.ActualHeight-tag.DesiredSize.Height-16;
            overlay.Children.Add(new Line{X1=point.X,Y1=point.Y,X2=x+tag.DesiredSize.Width/2,Y2=y+tag.DesiredSize.Height/2,Stroke=Brushes.Turquoise,StrokeThickness=1.5});
            var dot=new Ellipse{Width=10,Height=10,Stroke=Brushes.White,Fill=Brushes.Teal,StrokeThickness=2};Canvas.SetLeft(dot,point.X-5);Canvas.SetTop(dot,point.Y-5);overlay.Children.Add(dot);
            Canvas.SetLeft(tag,x);Canvas.SetTop(tag,y);overlay.Children.Add(tag);
        }
    }
}
