using System;
using System.IO;
using System.Diagnostics;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using System.Threading.Tasks;
using Windows.Devices.Custom;
using Windows.Devices.Enumeration;
using Windows.Security.Cryptography;

namespace CrowRipper {
 // Windows x64 SCSI_PASS_THROUGH with inline sense and data buffers.
 // Device access is subject to the console's device broker and driver policy.
 sealed partial class OpticalReader : IDisposable {
  public static readonly string Selector = CustomDevice.GetDeviceSelector(
   new Guid("53F56308-B6BF-11D0-94F2-00A0C91EFB8B"));
  const int Header = 56, Sense = 32, Data = Header + Sense;
  CustomDevice device;
  byte[] fastInput, fastOutput;
  bool useFastBuffers=true;
  readonly IOControlCode control = new IOControlCode(4, 0x401,
   (IOControlAccessMode)3, (IOControlBufferingMethod)0);
  OpticalReader(CustomDevice device) { this.device = device; }
  public static async Task<OpticalReader> OpenAsync(DeviceInformation info) {
   var d = await CustomDevice.FromIdAsync(info.Id, DeviceAccessMode.ReadWrite, DeviceSharingMode.Shared);
   if (d == null) throw new IOException("Xbox denied access to this optical drive.");
   return new OpticalReader(d);
  }
  static void U16(byte[] b, int p, int n) { b[p]=(byte)n; b[p+1]=(byte)(n>>8); }
  static void U32(byte[] b, int p, uint n) {
   for(int i=0;i<4;i++) b[p+i]=(byte)(n>>(8*i));
  }
  static uint Be32(byte[] b, int p) {
   return ((uint)b[p]<<24)|((uint)b[p+1]<<16)|((uint)b[p+2]<<8)|b[p+3];
  }
  async Task<string> RequestSenseAsync() {
   try {
    const int size = 18;
    var b = new byte[Data + size];
    U16(b,0,Header); b[6]=6; b[7]=Sense; b[8]=1;
    U32(b,12,size); U32(b,16,30); U32(b,24,Data); U32(b,32,Header);
    b[36]=0x03; b[40]=size;
    var input = CryptographicBuffer.CreateFromByteArray(b);
    var output = CryptographicBuffer.CreateFromByteArray(new byte[b.Length]);
    uint n = await device.SendIOControlAsync(control, input, output);
    CryptographicBuffer.CopyToByteArray(output, out byte[] response);
    if (n < Data + 4 || response.Length < Data + 4 || response[2] != 0) return "--";
    int format = response[Data] & 0x7f;
    if ((format == 0x70 || format == 0x71) && n >= Data + 14 && response.Length >= Data + 14)
     return (response[Data+2] & 15).ToString("X2") + "/" +
      response[Data+12].ToString("X2") + "/" + response[Data+13].ToString("X2");
    if (format == 0x72 || format == 0x73)
     return (response[Data+1] & 15).ToString("X2") + "/" +
      response[Data+2].ToString("X2") + "/" + response[Data+3].ToString("X2");
   } catch (Exception) { }
   return "--";
  }
  async Task<byte[]> CommandAsync(byte[] cdb, int size, byte[] outgoing = null) {
   int length=checked(Data+size);
   bool fast=cdb[0]==0x28 && useFastBuffers;
   byte[] b;
   if(fast) {
    if(fastInput==null || fastInput.Length<length) {
     fastInput=new byte[length]; fastOutput=new byte[length];
    }
    b=fastInput; Array.Clear(b,0,Data);
   } else b=new byte[length];
   U16(b,0,Header); b[6]=(byte)cdb.Length; b[7]=Sense; b[8]=(byte)(size == 0 ? 2 : outgoing == null ? 1 : 0);
   if (outgoing != null) { if (outgoing.Length != size) throw new ArgumentException("Invalid outgoing length."); Array.Copy(outgoing,0,b,Data,size); }
   U32(b,12,(uint)size); U32(b,16,30); U32(b,24,Data); U32(b,32,Header);
   Array.Copy(cdb,0,b,36,cdb.Length);
   uint returned;
   byte[] result;
   if(fast) {
    var input=b.AsBuffer(0,length);
    var output=fastOutput.AsBuffer(0,length);
    try {
     returned=await device.SendIOControlAsync(control,input,output);
    } catch(Exception) {
     // Some device brokers may reject managed-backed buffers. Retain the
     // original WinRT allocation path if it succeeds on this device.
     useFastBuffers=false; fastInput=null; fastOutput=null;
     try { return await CommandAsync(cdb,size,outgoing).ConfigureAwait(false); }
     catch { useFastBuffers=true; throw; }
    }
    result=fastOutput;
   } else {
    var input=CryptographicBuffer.CreateFromByteArray(b);
    var output=CryptographicBuffer.CreateFromByteArray(new byte[length]);
    returned=await device.SendIOControlAsync(control,input,output);
    CryptographicBuffer.CopyToByteArray(output,out result);
   }
   int available = (int)Math.Min((long)returned, length);
   string status = available >= 3 ? result[2].ToString("X2") : "--";
   string sense = "--";
   if (available >= Header + 4) {
    int response = result[Header] & 0x7f;
    if ((response == 0x70 || response == 0x71) && available >= Header + 14)
     sense = (result[Header+2] & 15).ToString("X2") + "/" +
      result[Header+12].ToString("X2") + "/" + result[Header+13].ToString("X2");
    else if (response == 0x72 || response == 0x73)
     sense = (result[Header+1] & 15).ToString("X2") + "/" +
      result[Header+2].ToString("X2") + "/" + result[Header+3].ToString("X2");
   }
   if (available >= 3 && result[2] == 2 && sense == "--") sense = await RequestSenseAsync();
   string detail = " CDB=" + cdb[0].ToString("X2") + " bytes=" + returned +
    "/" + (Data + size) + " status=" + status + " sense=" + sense;
   if (available >= 3 && result[2] != 0) throw new IOException("SCSI command rejected." + detail);
   if (available < Header) throw new IOException("Short SCSI header." + detail);
   uint actual = BitConverter.ToUInt32(result,12);
   if ((outgoing == null && available < Data + size) || actual != size)
    throw new IOException("Incomplete SCSI response, transfer=" + actual + "." + detail);
   if (outgoing != null || size == 0) return new byte[0];
   var payload = new byte[size]; Array.Copy(result,Data,payload,0,size); return payload;
  }
  // Test session allocation only. Always release the grant without reading keys.
  async Task<string> DiagnoseDvdSessionAsync() {
   var start = new IOControlCode(0x33, 0x400, (IOControlAccessMode)1, (IOControlBufferingMethod)0);
   var end = new IOControlCode(0x33, 0x403, (IOControlAccessMode)1, (IOControlBufferingMethod)0);
   try {
    var input = CryptographicBuffer.CreateFromByteArray(new byte[4]);
    var output = CryptographicBuffer.CreateFromByteArray(new byte[4]);
    uint n = await device.SendIOControlAsync(start,input,output);
    CryptographicBuffer.CopyToByteArray(output,out byte[] grant);
    if (n != 4 || grant.Length < 4)
     return "DVD session start returned an unexpected length: " + n;
    try {
     return "DVD session allocation succeeded; authentication and video access remain untested.";
    } finally {
     try {
      var releaseInput = CryptographicBuffer.CreateFromByteArray(grant);
      var releaseOutput = CryptographicBuffer.CreateFromByteArray(new byte[4]);
      await device.SendIOControlAsync(end,releaseInput,releaseOutput);
     } catch (Exception ex) {
      System.Diagnostics.Debug.WriteLine("DVD session release failed: " + ex.Message);
     }
    }
   } catch (Exception ex) {
    return "DVD session start failed: 0x" + ex.HResult.ToString("X8") + " " + ex.Message;
   }
  }
  public async Task<string> DiagnoseAsync() {
   var report = new System.Text.StringBuilder();
   report.AppendLine("CrowRipper optical diagnostics");
   var probes = new System.Collections.Generic.List<(string Name, byte[] Cdb, int Size)> {
    ("Get configuration", new byte[]{0x46,0,0,0,0,0,0,0,8,0}, 8),
    ("Read capacity", new byte[]{0x25,0,0,0,0,0,0,0,0,0}, 8),
    ("Read DVD copyright information", new byte[]{0xad,0,0,0,0,0,0,1,0,8,0,0}, 8),
    ("Read sector 0", new byte[]{0x28,0,0,0,0,0,0,0,1,0}, 2048),
    ("Read sector 432", new byte[]{0x28,0,0,0,1,0xb0,0,0,1,0}, 2048)
   };
   foreach (var probe in probes) {
    try {
     var b = new byte[Data + probe.Size];
     U16(b,0,Header); b[6]=(byte)probe.Cdb.Length; b[7]=Sense; b[8]=1;
     U32(b,12,(uint)probe.Size); U32(b,16,30); U32(b,24,Data); U32(b,32,Header);
     Array.Copy(probe.Cdb,0,b,36,probe.Cdb.Length);
     var input = CryptographicBuffer.CreateFromByteArray(b);
     var output = CryptographicBuffer.CreateFromByteArray(new byte[b.Length]);
     uint returned = await device.SendIOControlAsync(control,input,output);
     CryptographicBuffer.CopyToByteArray(output,out byte[] response);
     int available = (int)Math.Min((long)returned,response.Length);
     string status = available >= 3 ? response[2].ToString("X2") : "--";
     string transfer = available >= 16 ? BitConverter.ToUInt32(response,12).ToString() : "--";
     string sense = "--";
     if (available >= Header+4) {
      int format = response[Header] & 0x7f;
      if ((format == 0x70 || format == 0x71) && available >= Header+14)
       sense = (response[Header+2]&15).ToString("X2") + "/" +
        response[Header+12].ToString("X2") + "/" + response[Header+13].ToString("X2");
      else if (format == 0x72 || format == 0x73)
       sense = (response[Header+1]&15).ToString("X2") + "/" +
        response[Header+2].ToString("X2") + "/" + response[Header+3].ToString("X2");
     }
     report.AppendLine(probe.Name + " returned=" + returned + "/" + b.Length +
      " status=" + status + " transfer=" + transfer + " sense=" + sense);
     if (status == "02" && sense == "--")
      report.AppendLine("  Request sense: " + await RequestSenseAsync());
     if (status == "00" && available >= Data+8 && probe.Name == "Get configuration")
      report.AppendLine("  Profile=" + ((response[Data+6]<<8)|response[Data+7]).ToString("X4"));
     if (status == "00" && available >= Data+8 && probe.Name == "Read DVD copyright information")
      report.AppendLine("  Copyright type=" + response[Data+4].ToString("X2"));
    } catch (Exception ex) {
     report.AppendLine(probe.Name + " failed HRESULT=0x" + ex.HResult.ToString("X8") + " " + ex.Message);
    }
   }
   report.AppendLine(await DiagnoseDvdSessionAsync());
   return report.ToString();
  }
  public async Task CheckDvdProtectionAsync() {
   byte[] config;
   try {
    config = await CommandAsync(new byte[]{0x46,0,0,0,0,0,0,0,8,0},8);
   } catch (Exception) { return; }
   int profile = (config[6] << 8) | config[7];
   if (profile < 0x10 || profile > 0x2f) return;
   byte[] copyright;
   try {
    var cdb = new byte[12]; cdb[0]=0xad; cdb[7]=1; cdb[9]=8;
    copyright = await CommandAsync(cdb,8);
   } catch (Exception) { return; }
   if (copyright[4] != 0)
    throw new IOException("DVD reports copyright protection (type " + copyright[4] +
     "). This build cannot decrypt protected video.");
  }
  public async Task<long> GetSectorCountAsync() {
   var b = await CommandAsync(new byte[]{0x25,0,0,0,0,0,0,0,0,0},8);
   uint last = Be32(b,0), sectorSize = Be32(b,4);
   if (sectorSize != 2048 || last == uint.MaxValue)
    throw new IOException("Only 2048-byte data discs within READ(10) capacity are supported.");
   return (long)last + 1;
  }
  int maxReadSectors=32, cleanReads;
  bool autoProfile, tuning, transferStarted;
  int trialCalls, bestSectors;
  long trialBytes, trialTicks, readTicks, cssTicks, filterTicks;
  double bestRate;
  public int TransferSectors { get; private set; } = 32;
  public int CurrentReadSectors { get { return maxReadSectors; } }
  public int ChunkSectors { get { return maxReadSectors; } }
  public int ReadRetries { get; private set; }
  public int ReadCommands { get; private set; }
  public long ReadBytes { get; private set; }
  public bool PipelineWrites { get; private set; }
  public bool UsingFastBuffers { get { return useFastBuffers; } }
  public double ReadSeconds { get { return (double)readTicks/Stopwatch.Frequency; } }
  public double CssSeconds { get { return (double)cssTicks/Stopwatch.Frequency; } }
  public double FilterSeconds { get { return (double)filterTicks/Stopwatch.Frequency; } }
  public bool IsTuning { get { return tuning; } }
  public void ConfigureReadProfile(int profile) {
   autoProfile=profile==2;
   TransferSectors=profile==3 ? 8192 : autoProfile ? 2048 : profile==1 ? 256 : 32;
   PipelineWrites=profile>=1;
   maxReadSectors=autoProfile ? 256 : TransferSectors;
   cleanReads=0; ReadRetries=0; transferStarted=false; tuning=false;
  }
  public void BeginTransfer() {
   transferStarted=true; tuning=autoProfile;
   trialCalls=bestSectors=0; trialBytes=trialTicks=0; bestRate=0;
   readTicks=cssTicks=filterTicks=ReadBytes=0; ReadCommands=ReadRetries=0;
  }
  public void RecordCssTicks(long ticks) { if(transferStarted) cssTicks+=ticks; }
  public void RecordFilterTicks(long ticks) { if(transferStarted) filterTicks+=ticks; }
  void ObserveRead(int count,long ticks) {
   if(!tuning || count!=maxReadSectors || ticks<=0) return;
   trialCalls++; trialBytes+=(long)count*2048; trialTicks+=ticks;
   if(trialCalls<4 || trialBytes<8L*1024*1024) return;
   double rate=(double)trialBytes/trialTicks;
   if(bestSectors==0 || rate>bestRate*1.05) {
    bestRate=rate; bestSectors=maxReadSectors;
    if(maxReadSectors<TransferSectors) maxReadSectors=Math.Min(TransferSectors,maxReadSectors*2);
    else tuning=false;
   } else {
    maxReadSectors=bestSectors; tuning=false;
   }
   trialCalls=0; trialBytes=trialTicks=0;
   TrimReadBuffers(maxReadSectors);
  }
  void TrimReadBuffers(int sectors) {
   long limit=Math.Max(65536L,(long)sectors*2048+Data)*2;
   if(fastInput!=null && fastInput.Length>limit) { fastInput=null; fastOutput=null; }
  }
  public async Task<byte[]> ReadAsync(uint lba, ushort sectors) {
   byte[] data=null;
   int done=0, singleRetries=0;
   while(done<sectors) {
    int count=Math.Min(maxReadSectors,sectors-done);
    uint current=checked(lba+(uint)done);
    try {
     long started=Stopwatch.GetTimestamp();
     byte[] block;
     try { block=await ReadBlockAsync(current,(ushort)count).ConfigureAwait(false); }
     finally {
      long elapsed=Stopwatch.GetTimestamp()-started;
      if(transferStarted) { readTicks+=elapsed; ReadCommands++; }
     }
     long duration=Stopwatch.GetTimestamp()-started;
     if(transferStarted) { ReadBytes+=(long)count*2048; ObserveRead(count,duration); }
     if(!autoProfile && count==maxReadSectors && maxReadSectors<TransferSectors) {
      if(++cleanReads>=64) {
       maxReadSectors=Math.Min(TransferSectors,maxReadSectors*2);
       cleanReads=0;
      }
     }
     if(done==0 && count==sectors) return block;
     if(data==null) data=new byte[checked(sectors*2048)];
     Array.Copy(block,0,data,done*2048,block.Length);
     done+=count; singleRetries=0;
    } catch(Exception ex) when (ex is IOException || ex is System.Runtime.InteropServices.COMException || ex is ArgumentException) {
     cleanReads=0; tuning=false;
     if(count>1) {
      ReadRetries++;
      maxReadSectors=Math.Max(1,Math.Min(maxReadSectors,count/2));
      TrimReadBuffers(maxReadSectors);
      continue;
     }
     if(singleRetries<2) {
      ReadRetries++;
      await Task.Delay(singleRetries++==0 ? 150 : 400).ConfigureAwait(false);
      continue;
     }
     throw new IOException("Read failed at sector " + current + ". " + ex.Message,ex);
    }
   }
   return data ?? new byte[0];
  }
  Task<byte[]> ReadBlockAsync(uint lba, ushort sectors) {
   var cdb = new byte[10]; cdb[0]=0x28;
   cdb[2]=(byte)(lba>>24); cdb[3]=(byte)(lba>>16);
   cdb[4]=(byte)(lba>>8); cdb[5]=(byte)lba;
   cdb[7]=(byte)(sectors>>8); cdb[8]=(byte)sectors;
   return CommandAsync(cdb,checked(sectors*2048));
  }
  public void Dispose() { ClearMovieKeys(); fastInput=null; fastOutput=null; device = null; }
 }
}
