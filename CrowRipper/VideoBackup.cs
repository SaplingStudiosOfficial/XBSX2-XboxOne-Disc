using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Windows.Storage;

namespace CrowRipper {
 sealed class VideoBackup {
  sealed class Entry {
   public StorageFile File;
   public string[] Parents;
  }
  readonly List<Entry> files = new List<Entry>();
  readonly List<string[]> directories = new List<string[]>();
  long total;

  async Task ScanAsync(StorageFolder source, string[] parents, CancellationToken token) {
   token.ThrowIfCancellationRequested();
   foreach (var file in await source.GetFilesAsync()) {
    token.ThrowIfCancellationRequested();
    var properties = await file.GetBasicPropertiesAsync();
    total = checked(total + (long)properties.Size);
    files.Add(new Entry { File = file, Parents = parents });
   }
   foreach (var folder in await source.GetFoldersAsync()) {
    var path = new List<string>(parents) { folder.Name };
    var parts = path.ToArray();
    directories.Add(parts);
    await ScanAsync(folder, parts, token);
   }
  }
  static async Task<StorageFolder> EnsureFolderAsync(StorageFolder root, string[] parts) {
   foreach (var part in parts)
    root = await root.CreateFolderAsync(part, CreationCollisionOption.OpenIfExists);
   return root;
  }
  public async Task<string> CopyAsync(StorageFolder source, StorageFolder destination,
   string name, Action<long,long> progress, CancellationToken token) {
   if (await source.TryGetItemAsync("AACS") != null || await source.TryGetItemAsync("BDSVM") != null)
    throw new IOException("This Blu-ray contains protection data. Encrypted video backup is unsupported.");
   await ScanAsync(source, new string[0], token);
   token.ThrowIfCancellationRequested();
   StorageFolder partial = null;
   try {
    partial = await destination.CreateFolderAsync(Guid.NewGuid().ToString("N") + ".partial",
     CreationCollisionOption.FailIfExists);
    foreach (var parts in directories) {
     token.ThrowIfCancellationRequested();
     await EnsureFolderAsync(partial, parts);
    }
    long done = 0;
    var buffer = new byte[1024 * 1024];
    progress(0,total);
    foreach (var entry in files) {
     token.ThrowIfCancellationRequested();
     var folder = await EnsureFolderAsync(partial, entry.Parents);
     var target = await folder.CreateFileAsync(entry.File.Name, CreationCollisionOption.FailIfExists);
     using (var input = await entry.File.OpenStreamForReadAsync())
     using (var output = await target.OpenStreamForWriteAsync()) {
      int n;
      while ((n = await input.ReadAsync(buffer,0,buffer.Length,token)) > 0) {
       await output.WriteAsync(buffer,0,n,token);
       done += n;
       progress(done,total);
      }
      await output.FlushAsync(token);
     }
    }
    token.ThrowIfCancellationRequested();
    await partial.RenameAsync(name, NameCollisionOption.GenerateUniqueName);
    string result = partial.Name;
    partial = null;
    return result;
   } finally {
    if (partial != null) {
     try { await partial.DeleteAsync(StorageDeleteOption.PermanentDelete); }
     catch (Exception) { }
    }
   }
  }
 }
}
