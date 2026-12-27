using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Threading.Tasks;

namespace CrowRipper {
 sealed partial class OpticalReader {
  sealed class CssSession {
   public int Agid = -1;
   public byte[] Bus = new byte[5];
  }
  sealed class VobExtent {
   public uint Start;
   public ulong End;
   public byte[] Key;
  }
  byte[] movieDiscKey;
  readonly List<VobExtent> vobs = new List<VobExtent>();

  static void ClearBytes(byte[] b) { if (b != null) Array.Clear(b,0,b.Length); }
  async Task CloseCssAsync(CssSession session) {
   if (session == null) return;
   if (session.Agid >= 0) {
    try { await CommandAsync(KeyCommand(0xa4,0x3f,session.Agid,0),0); }
    catch (Exception) { }
    session.Agid = -1;
   }
   ClearBytes(session.Bus);
  }
  async Task<CssSession> OpenCssAsync() {
   var session = new CssSession();
   var secrets = new List<byte[]>();
   try {
    var allocation = await CommandAsync(KeyCommand(0xa4,0,0,8),8);
    session.Agid = (allocation[7] >> 6) & 3;
    var challenge = new byte[10]; secrets.Add(challenge);
    for (int i=0;i<10;i++) challenge[i]=(byte)i;
    var payload=KeyPayload(challenge); secrets.Add(payload);
    await CommandAsync(KeyCommand(0xa3,1,session.Agid,payload.Length),payload.Length,payload);
    var key1=ReverseField(await CommandAsync(KeyCommand(0xa4,2,session.Agid,12),12),5);
    secrets.Add(key1);
    var check=new byte[5]; secrets.Add(check);
    int variant=-1;
    for(int i=0;i<32;i++) {
     if(CssNative.CrowCryptKey(0,i,challenge,check)!=0) throw new IOException("CSS primitive failed.");
     bool equal=true; for(int j=0;j<5;j++) if(check[j]!=key1[j]) equal=false;
     if(equal) { variant=i; break; }
    }
    if(variant<0) throw new IOException("DVD authentication challenge did not match.");
    var driveChallenge=ReverseField(await CommandAsync(KeyCommand(0xa4,1,session.Agid,16),16),10);
    secrets.Add(driveChallenge);
    var key2=new byte[5]; secrets.Add(key2);
    if(CssNative.CrowCryptKey(1,variant,driveChallenge,key2)!=0) throw new IOException("CSS primitive failed.");
    var answer=KeyPayload(key2); secrets.Add(answer);
    await CommandAsync(KeyCommand(0xa3,3,session.Agid,answer.Length),answer.Length,answer);
    var busChallenge=new byte[10]; secrets.Add(busChallenge);
    Array.Copy(key1,0,busChallenge,0,5); Array.Copy(key2,0,busChallenge,5,5);
    if(CssNative.CrowCryptKey(2,variant,busChallenge,session.Bus)!=0) throw new IOException("CSS primitive failed.");
    return session;
   } catch {
    await CloseCssAsync(session); throw;
   } finally { foreach(var b in secrets) ClearBytes(b); }
  }
  async Task CheckAsfAsync() {
   var asf=await CommandAsync(KeyCommand(0xa4,5,0,8),8);
   if((asf[7]&1)==0) throw new IOException("Drive did not confirm DVD authentication.");
  }
  async Task<byte[]> ReadDiscKeyAsync() {
   var session=await OpenCssAsync();
   byte[] response=null, encrypted=null, key=null;
   try {
    var cdb=new byte[12]; cdb[0]=0xad; cdb[7]=2;
    cdb[8]=0x08; cdb[9]=0x04; cdb[10]=(byte)(session.Agid<<6);
    response=await CommandAsync(cdb,2052);
    await CheckAsfAsync();
    encrypted=new byte[2048]; key=new byte[5];
    for(int i=0;i<encrypted.Length;i++) encrypted[i]=(byte)(response[4+i]^session.Bus[4-i%5]);
    if(CssNative.CrowDiscKey(encrypted,key)!=0) throw new IOException("Could not verify DVD disc key.");
    var result=key; key=null; return result;
   } finally {
    ClearBytes(response); ClearBytes(encrypted); ClearBytes(key);
    await CloseCssAsync(session);
   }
  }
  async Task<byte[]> ReadTitleKeyAsync(uint lba) {
   var session=await OpenCssAsync();
   byte[] response=null, encrypted=null, key=null;
   try {
    var cdb=KeyCommand(0xa4,4,session.Agid,12);
    cdb[2]=(byte)(lba>>24); cdb[3]=(byte)(lba>>16);
    cdb[4]=(byte)(lba>>8); cdb[5]=(byte)lba;
    response=await CommandAsync(cdb,12);
    await CheckAsfAsync();
    encrypted=new byte[5]; key=new byte[5];
    for(int i=0;i<5;i++) encrypted[i]=(byte)(response[5+i]^session.Bus[4-i]);
    bool any=false; foreach(byte b in encrypted) if(b!=0) any=true;
    if(!any) throw new IOException("Drive returned no title key at sector " + lba + ".");
    if(CssNative.CrowTitleKey(movieDiscKey,encrypted,key)!=0) throw new IOException("Title key decode failed.");
    var result=key; key=null; return result;
   } finally {
    ClearBytes(response); ClearBytes(encrypted); ClearBytes(key);
    await CloseCssAsync(session);
   }
  }

  static uint Le32(byte[] b,int p) { return BitConverter.ToUInt32(b,p); }
  sealed class IsoEntry {
   public string Name;
   public uint Start, Length;
   public byte Flags;
  }
  static IsoEntry IsoRecord(byte[] b,int p,int limit) {
   int len=b[p];
   if(len<34 || p+len>limit || p+33>=limit || 33+b[p+32]>len)
    throw new IOException("Invalid ISO directory record.");
   int nameLen=b[p+32];
   string name=Encoding.ASCII.GetString(b,p+33,nameLen);
   int version=name.IndexOf(';'); if(version>=0) name=name.Substring(0,version);
   return new IsoEntry { Name=name, Start=Le32(b,p+2), Length=Le32(b,p+10), Flags=b[p+25] };
  }
  async Task<List<IsoEntry>> ReadIsoDirectoryAsync(uint start,uint length) {
   if(length==0 || length>16*1024*1024) throw new IOException("Unsupported ISO directory size.");
   ushort sectors=checked((ushort)(((ulong)length+2047)/2048));
   var bytes=await ReadAsync(start,sectors);
   var entries=new List<IsoEntry>();
   int end=(int)length;
   for(int p=0;p<end;) {
    int len=bytes[p];
    if(len==0) { p=((p/2048)+1)*2048; continue; }
    int boundary=Math.Min(end,((p/2048)+1)*2048);
    var entry=IsoRecord(bytes,p,boundary);
    entries.Add(entry); p+=len;
   }
   return entries;
  }
  static void RequireSingleExtent(IsoEntry entry) {
   if((entry.Flags&0x80)!=0) throw new IOException("Multi-extent ISO files are unsupported: " + entry.Name);
  }
  async Task FindVobsAsync() {
   IsoEntry root=null;
   for(uint lba=16;lba<32;lba++) {
    var sector=await ReadAsync(lba,1);
    if(Encoding.ASCII.GetString(sector,1,5)!="CD001" || sector[6]!=1) continue;
    if(sector[0]==1) { root=IsoRecord(sector,156,2048); break; }
    if(sector[0]==255) break;
   }
   if(root==null) throw new IOException("Protected DVD requires an ISO 9660 directory bridge. UDF-only discs are unsupported.");
   RequireSingleExtent(root);
   var rootEntries=await ReadIsoDirectoryAsync(root.Start,root.Length);
   IsoEntry video=rootEntries.Find(e=>string.Equals(e.Name,"VIDEO_TS",StringComparison.OrdinalIgnoreCase) && (e.Flags&2)!=0);
   if(video==null) throw new IOException("VIDEO_TS directory missing from ISO 9660.");
   RequireSingleExtent(video);
   var files=await ReadIsoDirectoryAsync(video.Start,video.Length);
   foreach(var file in files) {
    if((file.Flags&2)!=0 || !file.Name.EndsWith(".VOB",StringComparison.OrdinalIgnoreCase)) continue;
    RequireSingleExtent(file);
    if(file.Length==0) continue;
    ulong end=(ulong)file.Start+((ulong)file.Length+2047)/2048;
    if(end>uint.MaxValue+1UL) throw new IOException("VOB extent exceeds READ(10) capacity.");
    vobs.Add(new VobExtent { Start=file.Start, End=end });
   }
   vobs.Sort((a,b)=>a.Start.CompareTo(b.Start));
   if(vobs.Count==0) throw new IOException("No VOB files found in VIDEO_TS.");
   for(int i=1;i<vobs.Count;i++)
    if(vobs[i-1].End>vobs[i].Start) throw new IOException("Overlapping VOB extents are unsupported.");
  }
  public async Task PrepareBackupAsync() {
   var config=await CommandAsync(new byte[]{0x46,0,0,0,0,0,0,0,8,0},8);
   int profile=(config[6]<<8)|config[7];
   if(profile<0x10 || profile>0x2f) return;
   var copyright=await CommandAsync(new byte[]{0xad,0,0,0,0,0,0,1,0,8,0,0},8);
   if(copyright[4]==0) return;
   if(copyright[4]!=1) throw new IOException("Unsupported DVD protection type " + copyright[4] + ".");
   movieDiscKey=await ReadDiscKeyAsync();
   await FindVobsAsync();
  }
  static bool ScrambledPack(byte[] b,int index) {
   int p=index*2048;
   return b[p]==0 && b[p+1]==0 && b[p+2]==1 && b[p+3]==0xba && (b[p+0x14]&0x30)!=0;
  }
  VobExtent FindVob(ulong pos) {
   int lo=0, hi=vobs.Count-1;
   while(lo<=hi) {
    int mid=lo+(hi-lo)/2;
    var v=vobs[mid];
    if(pos<v.Start) hi=mid-1;
    else if(pos>=v.End) lo=mid+1;
    else return v;
   }
   return null;
  }
  public async Task<byte[]> ReadBackupAsync(uint lba,ushort count) {
   var data=await ReadAsync(lba,count).ConfigureAwait(false);
   if(movieDiscKey==null) return data;
   int i=0;
   while(i<count) {
    ulong pos=(ulong)lba+(uint)i;
    var extent=FindVob(pos);
    if(extent==null) {
     if(ScrambledPack(data,i)) throw new IOException("Scrambled pack outside known VOB extents at sector " + pos + ".");
     i++; continue;
    }
    int run=(int)Math.Min((ulong)(count-i),extent.End-pos);
    bool scrambled=false;
    for(int j=0;j<run;j++) if(ScrambledPack(data,i+j)) { scrambled=true; break; }
    if(scrambled) {
     if(extent.Key==null) {
      int first=0; while(first<run && !ScrambledPack(data,i+first)) first++;
      extent.Key=await ReadTitleKeyAsync(checked((uint)(pos+(uint)first))).ConfigureAwait(false);
     }
     if(CssNative.CrowUnscrambleBlocks(extent.Key,data,i,run)<0)
      throw new IOException("CSS sector decoding failed at sector " + pos + ".");
    }
    i+=run;
   }
   return data;
  }
  void ClearMovieKeys() {
   ClearBytes(movieDiscKey); movieDiscKey=null;
   foreach(var v in vobs) ClearBytes(v.Key);
   vobs.Clear();
  }
 }
}
