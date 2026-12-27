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
  sealed class VideoSource {
   public StorageFolder Root { get; set; }
   public string Name { get; set; }
  }
  bool ready;
  CancellationTokenSource cancellation;
  public MainPage() {
   InitializeComponent();
   Loaded += async (s,e) => { ready = true; await RefreshAsync(); };
  }
  sealed class WriteMeter {
   long ticks;
   public double Seconds { get { return (double)Interlocked.Read(ref ticks)/Stopwatch.Frequency; } }
   public async Task WriteAsync(Stream stream, byte[] bytes, CancellationToken token) {
    long start=Stopwatch.GetTimestamp();
    try { await stream.WriteAsync(bytes,0,bytes.Length,token).ConfigureAwait(false); }
    finally { Interlocked.Add(ref ticks,Stopwatch.GetTimestamp()-start); }
   }
   public async Task FlushAsync(Stream stream, CancellationToken token) {
    long start=Stopwatch.GetTimestamp();
    try { await stream.FlushAsync(token).ConfigureAwait(false); }
    finally { Interlocked.Add(ref ticks,Stopwatch.GetTimestamp()-start); }
   }
  }
  async Task SavePerformanceAsync(OpticalReader reader, WriteMeter writes, Stopwatch clock) {
   try {
    double seconds=clock.Elapsed.TotalSeconds;
    string report=string.Format(
     "CrowRipper transfer performance\nElapsed: {0:F2} s\nDisc data: {1:F2} MiB\nAverage disc throughput: {2:F2} MiB/s\nRead commands: {3}\nRead retries: {4}\nFinal request size: {5} KiB\nManaged buffers: {6}\nDisc reads: {7:F2} s\nCSS processing and title keys: {8:F2} s\nMovie filtering: {9:F2} s\nUSB writes and flush: {10:F2} s\nStage times may overlap. Metadata preparation is excluded.\n",
     seconds,reader.ReadBytes/1048576.0,reader.ReadBytes/1048576.0/Math.Max(seconds,0.001),
     reader.ReadCommands,reader.ReadRetries,reader.CurrentReadSectors*2,reader.UsingFastBuffers,
     reader.ReadSeconds,reader.CssSeconds,reader.FilterSeconds,writes.Seconds);
    var file=await ApplicationData.Current.LocalFolder.CreateFileAsync("CrowRipper-performance.txt",CreationCollisionOption.ReplaceExisting);
    await FileIO.WriteTextAsync(file,report);
   } catch(Exception ex) { Debug.WriteLine("Performance report unavailable: " + ex.Message); }
  }
  async Task RefreshAsync() {
   try {
    Status.Text = "Scanning devices…";
    var folders = await KnownFolders.RemovableDevices.GetFoldersAsync();
    Destinations.ItemsSource = folders;
    if (folders.Count > 0) Destinations.SelectedIndex = 0;
    if (ModeBox.SelectedIndex == 1) {
     SourceLabel.Text = "Accessible video volume";
     var sources = new System.Collections.Generic.List<VideoSource>();
     foreach (var folder in folders) {
      try {
       bool dvd = await folder.TryGetItemAsync("VIDEO_TS") is StorageFolder;
       bool bd = await folder.TryGetItemAsync("BDMV") is StorageFolder;
       if (dvd || bd) sources.Add(new VideoSource {
        Root = folder, Name = folder.Name + "  •  " + (bd ? "Blu-ray" : "DVD-Video")
       });
      } catch (Exception) { }
     }
     Drives.ItemsSource = sources;
     if (sources.Count > 0) {
      Drives.SelectedIndex = 0;
      if (folders.Count > 1)
       for (int i=0;i<folders.Count;i++)
        if (!SameFolder(sources[0].Root, folders[i])) { Destinations.SelectedIndex=i; break; }
     }
     Status.Text = sources.Count == 0
      ? "Xbox exposed no VIDEO_TS or BDMV volume to this app."
      : "Choose a different USB destination. Encrypted video is unsupported.";
    } else {
     SourceLabel.Text = "Optical drive";
     var drives = await DeviceInformation.FindAllAsync(OpticalReader.Selector);
     Drives.ItemsSource = drives.ToArray();
     if (drives.Count > 0) Drives.SelectedIndex = 0;
     Status.Text = drives.Count == 0 ? "No optical drive exposed to this app." :
      folders.Count == 0 ? "No accessible removable storage found." : "Ready to rip a data disc.";
    }
   } catch (Exception ex) { Status.Text = "Device scan failed: " + ex.Message; }
  }
  static bool SameFolder(StorageFolder a, StorageFolder b) {
   if (!string.IsNullOrEmpty(a.Path) && !string.IsNullOrEmpty(b.Path))
    return string.Equals(a.Path,b.Path,StringComparison.OrdinalIgnoreCase);
   return string.Equals(a.Name,b.Name,StringComparison.OrdinalIgnoreCase);
  }
  async void ModeChanged(object sender, SelectionChangedEventArgs e) {
   if (ready && cancellation == null) {
    StereoBox.Visibility = SubtitleBox.Visibility = InspectButton.Visibility = ModeBox.SelectedIndex == 2 ? Visibility.Visible : Visibility.Collapsed;
    ProfileLabel.Visibility = ReadProfile.Visibility = ModeBox.SelectedIndex == 1 ? Visibility.Collapsed : Visibility.Visible;
    await RefreshAsync();
   }
  }
  async void RefreshClick(object sender, RoutedEventArgs e) { await RefreshAsync(); }
  void SetBusy(bool busy) {
   ModeBox.IsEnabled = Drives.IsEnabled = Destinations.IsEnabled = ImageName.IsEnabled = StereoBox.IsEnabled = SubtitleBox.IsEnabled = ReadProfile.IsEnabled = InspectButton.IsEnabled = !busy;
   RefreshButton.IsEnabled = StartButton.IsEnabled = DiagnosticButton.IsEnabled = AuthButton.IsEnabled = !busy; CancelButton.IsEnabled = busy;
  }
  async void InspectClick(object sender, RoutedEventArgs e) {
   var drive=Drives.SelectedItem as DeviceInformation;
   if(drive==null || ModeBox.SelectedIndex!=2) {
    Status.Text="Select a drive and Movie only first."; return;
   }
   SetBusy(true);
   try {
    Status.Text="Reading DVD title and stream metadata…";
    using(var reader=await OpticalReader.OpenAsync(drive)) {
     reader.ConfigureReadProfile(ReadProfile.SelectedIndex);
     await reader.PrepareBackupAsync();
     var plan=await reader.PrepareMovieAsync(SubtitleBox.IsChecked==true,StereoBox.IsChecked==true);
     double bytes=plan.TotalSectors*2048.0;
     Status.Text=string.Format("{0}  •  English {1}  •  {2} subtitle streams\nPlanned movie reads {3:F2} GB ({4:F2} GiB). Metadata and retries add to this.",
      plan.Description,plan.AudioDescription,plan.SubtitleCount,bytes/1000000000.0,bytes/1073741824.0);
    }
   } catch(Exception ex) { Status.Text="Movie inspection failed: " + ex.Message; }
   finally { SetBusy(false); }
  }
  async void AuthClick(object sender, RoutedEventArgs e) {
   var drive = Drives.SelectedItem as DeviceInformation;
   if (drive == null || ModeBox.SelectedIndex != 0) {
    Status.Text = "Select an optical drive in Disc image mode first."; return;
   }
   SetBusy(true);
   try {
    Status.Text = "Testing DVD authentication…";
    string report;
    try {
     using (var reader = await OpticalReader.OpenAsync(drive))
      report = await reader.TestDvdAuthenticationAsync();
    } catch (Exception ex) { report = "Drive open failed: " + ex.Message; }
    Status.Text = report;
    var file = await ApplicationData.Current.LocalFolder.CreateFileAsync(
     "CrowRipper-auth-test.txt", CreationCollisionOption.ReplaceExisting);
    await FileIO.WriteTextAsync(file,report);
    Status.Text += "\nSaved to app LocalState: CrowRipper-auth-test.txt";
   } catch (Exception ex) { Status.Text += "\nCould not save test report: " + ex.Message; }
   finally { SetBusy(false); }
  }
  async void DiagnosticClick(object sender, RoutedEventArgs e) {
   var drive = Drives.SelectedItem as DeviceInformation;
   if (drive == null || ModeBox.SelectedIndex != 0) {
    Status.Text = "Select an optical drive in Disc image mode first."; return;
   }
   SetBusy(true);
   try {
    Status.Text = "Running read-only drive diagnostics…";
    string report;
    try {
     using (var reader = await OpticalReader.OpenAsync(drive)) {
      report = await reader.DiagnoseAsync();
     }
    } catch (Exception ex) {
     report = "CrowRipper optical diagnostics\nOpen or diagnostic failed: 0x" +
      ex.HResult.ToString("X8") + " " + ex.Message;
    }
    Status.Text = report;
    var file = await ApplicationData.Current.LocalFolder.CreateFileAsync(
     "CrowRipper-diagnostics.txt", CreationCollisionOption.ReplaceExisting);
    await FileIO.WriteTextAsync(file,report);
    Status.Text += "\nSaved to app LocalState: CrowRipper-diagnostics.txt";
   } catch (Exception ex) { Status.Text += "\nCould not save diagnostics: " + ex.Message; }
   finally { SetBusy(false); }
  }
  void CancelClick(object sender, RoutedEventArgs e) { cancellation?.Cancel(); }
  async void StartClick(object sender, RoutedEventArgs e) {
   var drive = Drives.SelectedItem as DeviceInformation;
   var folder = Destinations.SelectedItem as StorageFolder;
   var video = Drives.SelectedItem as VideoSource;
   bool videoMode = ModeBox.SelectedIndex == 1;
   bool movieMode = ModeBox.SelectedIndex == 2;
   if (folder == null || (videoMode ? video == null : drive == null)) {
    Status.Text = "Select a source and destination first."; return;
   }
   if (videoMode && SameFolder(video.Root, folder)) {
    Status.Text = "Choose a different destination from the source volume."; return;
   }
   string name = (ImageName.Text ?? "").Trim();
   if (name.EndsWith(".iso", StringComparison.OrdinalIgnoreCase) || name.EndsWith(".mpg", StringComparison.OrdinalIgnoreCase)) name = name.Substring(0,name.Length-4);
   if (string.IsNullOrWhiteSpace(name) || name == "." || name == ".." ||
       name.IndexOfAny(new char[]{'/', '\\', ':', '*', '?', '"', '<', '>', '|'}) >= 0 ||
       name.EndsWith(".") || name.EndsWith(" ")) { Status.Text = "Enter a valid image name."; return; }
   StorageFile partial = null;
   cancellation = new CancellationTokenSource();
   SetBusy(true); Progress.Value = 0;
   try {
    if (videoMode) {
     Status.Text = "Scanning video folders…";
     var clock = Stopwatch.StartNew();
     var copy = new VideoBackup();
     string result = await copy.CopyAsync(video.Root, folder, name, (done,total) => {
      Progress.Value = total > 0 ? 100.0 * done / total : 0;
      double rate = done / Math.Max(clock.Elapsed.TotalSeconds,0.01) / 1048576;
      Status.Text = string.Format("{0:F1}%  •  {1:F1} MiB/s", Progress.Value, rate);
     }, cancellation.Token);
     Progress.Value = 100;
     Status.Text = "Folder backup complete: " + result + ". Playback has not been verified.";
     return;
    }
    Status.Text = "Opening optical drive…";
    using (var reader = await OpticalReader.OpenAsync(drive)) {
     reader.ConfigureReadProfile(ReadProfile.SelectedIndex);
     Status.Text = "Preparing disc access…";
     await reader.PrepareBackupAsync();
     if (movieMode) {
      Status.Text = "Selecting the longest supported DVD title…";
      var plan = await reader.PrepareMovieAsync(SubtitleBox.IsChecked == true,StereoBox.IsChecked == true);
      cancellation.Token.ThrowIfCancellationRequested();
      partial = await folder.CreateFileAsync(Guid.NewGuid().ToString("N") + ".partial.mpg", CreationCollisionOption.FailIfExists);
      reader.BeginTransfer();
      var writes=new WriteMeter();
      var timer = Stopwatch.StartNew();
      long lastMovieUi=-250;
      using (var stream = await partial.OpenStreamForWriteAsync()) {
       Task pending=Task.CompletedTask;
       try {
        while (true) {
         cancellation.Token.ThrowIfCancellationRequested();
         var chunk=await reader.ReadMovieChunkAsync(plan);
         if(chunk==null) break;
         await pending;
         pending=writes.WriteAsync(stream,chunk,cancellation.Token);
         if(!reader.PipelineWrites) await pending;
         if(timer.ElapsedMilliseconds-lastMovieUi>=250) {
          lastMovieUi=timer.ElapsedMilliseconds;
          Progress.Value=100.0*plan.ProcessedSectors/plan.TotalSectors;
          Status.Text=string.Format("{0:F1}%  •  {1}  •  {2} KiB reads  •  {3} retries",
           Progress.Value,plan.Description,reader.CurrentReadSectors*2,reader.ReadRetries);
         }
        }
       } finally { await pending; }
       var endCode=new byte[]{0,0,1,0xb9};
       await writes.WriteAsync(stream,endCode,cancellation.Token);
       await writes.FlushAsync(stream,cancellation.Token);
      }
      timer.Stop();
      await SavePerformanceAsync(reader,writes,timer);
      cancellation.Token.ThrowIfCancellationRequested();
      await partial.RenameAsync(name + ".mpg", NameCollisionOption.GenerateUniqueName);
      Status.Text = "Movie export complete: " + partial.Name + ". Check playback and subtitles in your player.";
      partial = null; Progress.Value = 100;
      return;
     }
     long sectors = await reader.GetSectorCountAsync();
     cancellation.Token.ThrowIfCancellationRequested();
     partial = await folder.CreateFileAsync(Guid.NewGuid().ToString("N") + ".partial.iso", CreationCollisionOption.FailIfExists);
     reader.BeginTransfer();
     var isoWrites=new WriteMeter();
     var clock=Stopwatch.StartNew();
     long lastUi=-250;
     using (var stream=await partial.OpenStreamForWriteAsync()) {
      long lba=0;
      Task pending=Task.CompletedTask;
      try {
       while(lba<sectors) {
        cancellation.Token.ThrowIfCancellationRequested();
        ushort count=(ushort)Math.Min((long)reader.ChunkSectors,sectors-lba);
        var bytes=await reader.ReadBackupAsync(checked((uint)lba),count);
        await pending;
        pending=isoWrites.WriteAsync(stream,bytes,cancellation.Token);
        if(!reader.PipelineWrites) await pending;
        lba+=count;
        if(clock.ElapsedMilliseconds-lastUi>=250) {
         lastUi=clock.ElapsedMilliseconds;
         double rate=lba*2048.0/Math.Max(clock.Elapsed.TotalSeconds,0.01)/1048576;
         Progress.Value=100.0*lba/sectors;
         Status.Text=string.Format("{0:F1}%  •  {1:F1} MiB/s  •  {2} KiB reads  •  {3} retries",
          Progress.Value,rate,reader.CurrentReadSectors*2,reader.ReadRetries);
        }
       }
      } finally { await pending; }
      await isoWrites.FlushAsync(stream,cancellation.Token);
     }
     clock.Stop();
     await SavePerformanceAsync(reader,isoWrites,clock);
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
