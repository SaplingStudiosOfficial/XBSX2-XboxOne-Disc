using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Windows.Devices.Enumeration;
using Windows.Storage;
using Windows.UI.Xaml;
using Windows.UI.Xaml.Controls;

namespace CrowRipper {
 public sealed partial class MainPage : Page {
  CancellationTokenSource cancellation;
  public MainPage() {
   InitializeComponent();
   Loaded += async (s,e) => await RefreshAsync();
  }
  async Task RefreshAsync() {
   try {
    Status.Text = "Scanning devices…";
    var drives = await DeviceInformation.FindAllAsync(OpticalReader.Selector);
    Drives.ItemsSource = drives.ToArray();
    if (drives.Count > 0) Drives.SelectedIndex = 0;
    var folders = await KnownFolders.RemovableDevices.GetFoldersAsync();
    Destinations.ItemsSource = folders;
    if (folders.Count > 0) Destinations.SelectedIndex = 0;
    Status.Text = drives.Count == 0 ? "No optical drive exposed to this app." :
     folders.Count == 0 ? "No accessible removable storage found." : "Ready to rip a data disc.";
   } catch (Exception ex) { Status.Text = "Device scan failed: " + ex.Message; }
  }
  async void RefreshClick(object sender, RoutedEventArgs e) { await RefreshAsync(); }
  void SetBusy(bool busy) {
   Drives.IsEnabled = Destinations.IsEnabled = ImageName.IsEnabled = !busy;
   RefreshButton.IsEnabled = StartButton.IsEnabled = !busy; CancelButton.IsEnabled = busy;
  }
  void CancelClick(object sender, RoutedEventArgs e) { cancellation?.Cancel(); }
  async void StartClick(object sender, RoutedEventArgs e) {
   var drive = Drives.SelectedItem as DeviceInformation;
   var folder = Destinations.SelectedItem as StorageFolder;
   if (drive == null || folder == null) { Status.Text = "Select a drive and destination first."; return; }
   string name = (ImageName.Text ?? "").Trim();
   if (name.EndsWith(".iso", StringComparison.OrdinalIgnoreCase)) name = name.Substring(0,name.Length-4);
   if (string.IsNullOrWhiteSpace(name) || name == "." || name == ".." ||
       name.IndexOfAny(new char[]{'/', '\\', ':', '*', '?', '"', '<', '>', '|'}) >= 0 ||
       name.EndsWith(".") || name.EndsWith(" ")) { Status.Text = "Enter a valid image name."; return; }
   StorageFile partial = null;
   cancellation = new CancellationTokenSource();
   SetBusy(true); Progress.Value = 0;
   try {
    Status.Text = "Opening optical drive…";
    using (var reader = await OpticalReader.OpenAsync(drive)) {
     long sectors = await reader.GetSectorCountAsync();
     cancellation.Token.ThrowIfCancellationRequested();
     partial = await folder.CreateFileAsync(Guid.NewGuid().ToString("N") + ".partial.iso", CreationCollisionOption.FailIfExists);
     var clock = Stopwatch.StartNew();
     using (var stream = await partial.OpenStreamForWriteAsync()) {
      long lba = 0;
      while (lba < sectors) {
       cancellation.Token.ThrowIfCancellationRequested();
       ushort count = (ushort)Math.Min(32, sectors-lba);
       var bytes = await reader.ReadAsync(checked((uint)lba),count);
       await stream.WriteAsync(bytes,0,bytes.Length,cancellation.Token);
       lba += count;
       double rate = lba * 2048.0 / Math.Max(clock.Elapsed.TotalSeconds,0.01) / 1048576;
       Progress.Value = 100.0 * lba / sectors;
       Status.Text = string.Format("{0:F1}%  •  {1:F1} MiB/s  •  {2:F1} / {3:F1} GiB",
        Progress.Value,rate,lba*2048.0/1073741824,sectors*2048.0/1073741824);
      }
      await stream.FlushAsync(cancellation.Token);
     }
    }
    cancellation.Token.ThrowIfCancellationRequested();
    await partial.RenameAsync(name + ".iso", NameCollisionOption.GenerateUniqueName);
    Status.Text = "Finished: " + partial.Name;
    partial = null; Progress.Value = 100;
   } catch (OperationCanceledException) { Status.Text = "Rip cancelled."; }
     catch (Exception ex) { Status.Text = "Rip failed: " + ex.Message; }
   finally {
    if (partial != null) {
     try { await partial.DeleteAsync(StorageDeleteOption.PermanentDelete); }
     catch (Exception) { Status.Text += " An incomplete image may remain on the USB drive."; }
    }
    cancellation.Dispose(); cancellation = null; SetBusy(false);
   }
  }
 }
}
