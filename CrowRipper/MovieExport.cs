using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Threading.Tasks;

namespace CrowRipper {
 sealed partial class OpticalReader {
  internal sealed class MovieSegment {
   internal uint Start;
   internal long Count;
  }
  public sealed class MoviePlan {
   internal readonly List<MovieSegment> Segments=new List<MovieSegment>();
   internal readonly HashSet<int> Audio=new HashSet<int>();
   internal readonly HashSet<int> Subtitles=new HashSet<int>();
   internal int SegmentIndex;
   internal long Offset;
   public long TotalSectors { get; internal set; }
   public long ProcessedSectors { get; internal set; }
   public string Description { get; internal set; }
  }
  sealed class TitleCandidate {
   internal int Set;
   internal uint First, Last;
   internal int Seconds;
   internal byte[] Ifo;
   internal int Pgc;
  }
  static ushort B16(byte[] b,int p) { return (ushort)((b[p]<<8)|b[p+1]); }
  static int Bcd(byte b) { return (b>>4)*10+(b&15); }
  static void Range(byte[] b,int p,int n) {
   if(p<0 || n<0 || p>b.Length-n) throw new IOException("Invalid DVD navigation table.");
  }
  static int Table(byte[] b,int pointer) {
   Range(b,pointer,4);
   ulong offset=(ulong)Be32(b,pointer)*2048;
   if(offset==0 || offset>int.MaxValue) throw new IOException("Missing DVD navigation table.");
   int p=(int)offset; Range(b,p,8); return p;
  }
  async Task<List<IsoEntry>> MovieVideoFilesAsync() {
   IsoEntry root=null;
   for(uint lba=16;lba<32;lba++) {
    var b=await ReadAsync(lba,1);
    if(Encoding.ASCII.GetString(b,1,5)!="CD001" || b[6]!=1) continue;
    if(b[0]==1) { root=IsoRecord(b,156,2048); break; }
    if(b[0]==255) break;
   }
   if(root==null) throw new IOException("Movie-only export requires an ISO 9660 directory bridge.");
   var entries=await ReadIsoDirectoryAsync(root.Start,root.Length);
   var video=entries.Find(e=>string.Equals(e.Name,"VIDEO_TS",StringComparison.OrdinalIgnoreCase) && (e.Flags&2)!=0);
   if(video==null) throw new IOException("VIDEO_TS directory not found.");
   RequireSingleExtent(video);
   return await ReadIsoDirectoryAsync(video.Start,video.Length);
  }
  async Task<byte[]> MovieIfoAsync(List<IsoEntry> files,string name) {
   var f=files.Find(e=>string.Equals(e.Name,name,StringComparison.OrdinalIgnoreCase));
   if(f==null) throw new IOException("Missing " + name + ".");
   RequireSingleExtent(f);
   if(f.Length==0 || f.Length>16*1024*1024) throw new IOException("Invalid IFO size.");
   var b=await ReadAsync(f.Start,checked((ushort)(((ulong)f.Length+2047)/2048)));
   Array.Resize(ref b,(int)f.Length); return b;
  }
  static TitleCandidate ParseTitle(byte[] ifo,int set,int title) {
   if(ifo.Length<0x350 || Encoding.ASCII.GetString(ifo,0,12)!="DVDVIDEO-VTS")
    throw new IOException("Invalid VTS IFO.");
   int ptt=Table(ifo,0xc8), pgcit=Table(ifo,0xcc);
   int titles=B16(ifo,ptt);
   if(title<1 || title>titles) throw new IOException("Invalid title number.");
   Range(ifo,ptt+8,titles*4);
   int start=checked(ptt+(int)Be32(ifo,ptt+8+(title-1)*4));
   int stop=title<titles ? checked(ptt+(int)Be32(ifo,ptt+8+title*4)) :
    checked(ptt+(int)Be32(ifo,ptt+4)+1);
   if(stop<=start || (stop-start)%4!=0) throw new IOException("Invalid chapter table.");
   Range(ifo,start,stop-start);
   int pgcn=B16(ifo,start), firstProgram=B16(ifo,start+2);
   if(firstProgram!=1) throw new IOException("Title begins within a program chain.");
   for(int p=start;p<stop;p+=4)
    if(B16(ifo,p)!=pgcn) throw new IOException("Multi-chain titles are unsupported.");
   // Do not include another title that shares this program chain.
   for(int t=1;t<=titles;t++) if(t!=title) {
    int q=checked(ptt+(int)Be32(ifo,ptt+8+(t-1)*4));
    Range(ifo,q,4);
    if(B16(ifo,q)==pgcn) throw new IOException("Shared program chains are unsupported.");
   }
   if(pgcn<1 || pgcn>B16(ifo,pgcit)) throw new IOException("Invalid program chain.");
   Range(ifo,pgcit+8+(pgcn-1)*8,8);
   int pgc=checked(pgcit+(int)Be32(ifo,pgcit+8+(pgcn-1)*8+4));
   Range(ifo,pgc,236);
   int cells=ifo[pgc+3], cellTable=checked(pgc+B16(ifo,pgc+0xe8));
   if(cells==0) throw new IOException("Empty program chain.");
   Range(ifo,cellTable,cells*24);
   uint first=0,last=0;
   for(int i=0;i<cells;i++) {
    int c=cellTable+i*24;
    if((ifo[c]&0xf4)!=0 || ifo[c+3]!=0) throw new IOException("Angle, interleaved or scripted cells are unsupported.");
    uint a=Be32(ifo,c+8), z=Be32(ifo,c+20);
    if(z<a || (i>0 && (ulong)a!=(ulong)last+1))
     throw new IOException("Non-contiguous cells are unsupported.");
    if(i==0) first=a;
    last=z;
   }
   int seconds=Bcd(ifo[pgc+4])*3600+Bcd(ifo[pgc+5])*60+Bcd(ifo[pgc+6]);
   return new TitleCandidate { Set=set, First=first, Last=last, Seconds=seconds, Ifo=ifo, Pgc=pgc };
  }
  static bool English(byte[] b,int p) {
   return ((b[p]>>2)&3)==1 && b[p+2]==(byte)'e' && b[p+3]==(byte)'n';
  }
  static int AudioId(int format,int stream) {
   switch(format) {
    case 0: return 0x80+stream;
    case 2: case 3: return 0xc0+stream;
    case 4: return 0xa0+stream;
    case 6: return 0x88+stream;
    default: return -1;
   }
  }
  static void SelectMovieStreams(TitleCandidate title,MoviePlan plan,bool subtitles) {
   var b=title.Ifo; int pgc=title.Pgc;
   int chosen=-1, best=-1;
   int audioCount=Math.Min(8,(int)b[0x203]);
   for(int i=0;i<audioCount;i++) {
    int attr=0x204+i*8, control=pgc+12+i*2;
    if((b[control]&0x80)==0 || !English(b,attr)) continue;
    int id=AudioId(b[attr]>>5,b[control]&7);
    if(id<0) continue;
    int extension=b[attr+5], score=extension==1 ? 2 : extension==0 ? 1 : -1;
    if(score<0) continue;
    if(score>best) { best=score; chosen=id; }
   }
   if(chosen<0) throw new IOException("No supported English audio stream is identified in the main title.");
   plan.Audio.Add(chosen);
   if(subtitles) {
    int subCount=Math.Min(32,(int)b[0x255]);
    bool wide=((b[0x200]>>2)&3)==3;
    for(int i=0;i<subCount;i++) {
     int attr=0x256+i*6, control=pgc+0x1c+i*4;
     if((b[control]&0x80)==0 || ((b[attr]>>6)&3)!=1 || b[attr+2]!=(byte)'e' || b[attr+3]!=(byte)'n') continue;
     int stream=b[control+(wide ? 1 : 0)]&31;
     plan.Subtitles.Add(0x20+stream);
    }
   }
  }
  public async Task<MoviePlan> PrepareMovieAsync(bool subtitles) {
   var files=await MovieVideoFilesAsync();
   var vmg=await MovieIfoAsync(files,"VIDEO_TS.IFO");
   if(vmg.Length<0xd0 || Encoding.ASCII.GetString(vmg,0,12)!="DVDVIDEO-VMG")
    throw new IOException("Invalid video manager IFO.");
   int table=Table(vmg,0xc4), count=B16(vmg,table);
   Range(vmg,table+8,count*12);
   TitleCandidate best=null;
   var cache=new Dictionary<int,byte[]>();
   for(int i=0;i<count;i++) {
    int p=table+8+i*12, set=vmg[p+6], title=vmg[p+7];
    if(set<1 || set>99 || title<1 || vmg[p+1]!=1) continue;
    if(!cache.ContainsKey(set))
     cache[set]=await MovieIfoAsync(files,string.Format("VTS_{0:D2}_0.IFO",set));
    TitleCandidate candidate;
    try { candidate=ParseTitle(cache[set],set,title); }
    catch(IOException) { continue; }
    catch(OverflowException) { continue; }
    if(best==null || candidate.Seconds>best.Seconds) best=candidate;
   }
   if(best==null) throw new IOException("No supported linear DVD title found.");
   var plan=new MoviePlan();
   SelectMovieStreams(best,plan,subtitles);
   string prefix=string.Format("VTS_{0:D2}_",best.Set);
   ulong logical=0, begin=best.First, end=(ulong)best.Last+1;
   for(int n=1;n<=9;n++) {
    string name=prefix+n+".VOB";
    var f=files.Find(e=>string.Equals(e.Name,name,StringComparison.OrdinalIgnoreCase));
    if(f==null) break;
    RequireSingleExtent(f);
    ulong length=((ulong)f.Length+2047)/2048;
    ulong from=Math.Max(begin,logical), to=Math.Min(end,logical+length);
    if(to>from) {
     ulong physical=(ulong)f.Start+from-logical;
     if(physical>uint.MaxValue) throw new IOException("VOB extent exceeds drive capacity.");
     plan.Segments.Add(new MovieSegment { Start=(uint)physical, Count=checked((long)(to-from)) });
     plan.TotalSectors=checked(plan.TotalSectors+(long)(to-from));
    }
    logical+=length;
   }
   if(plan.TotalSectors==0 || (ulong)plan.TotalSectors!=end-begin)
    throw new IOException("Movie title extends beyond the available VOB files.");
   plan.Description=string.Format("Title set {0:D2}, {1} minutes",best.Set,best.Seconds/60);
   return plan;
  }
  static void WriteMovieSector(byte[] b,int offset,MoviePlan plan,MemoryStream output) {
   int end=offset+2048;
   if(b[offset]!=0 || b[offset+1]!=0 || b[offset+2]!=1 || b[offset+3]!=0xba)
    throw new IOException("Unexpected DVD pack header.");
   int p=offset+14+(b[offset+13]&7);
   if(p>end) throw new IOException("Invalid DVD pack header.");
   long start=output.Position;
   output.Write(b,offset,p-offset);
   bool media=false;
   while(p+6<=end) {
    if(b[p]==0xff) break;
    if(b[p]!=0 || b[p+1]!=0 || b[p+2]!=1) throw new IOException("Invalid DVD packet boundary.");
    int id=b[p+3], length=(b[p+4]<<8)|b[p+5];
    if(length==0 || p+6+length>end) throw new IOException("Unsupported DVD packet length.");
    bool keep=true, payload=false;
    if(id>=0xc0 && id<=0xdf) { keep=plan.Audio.Contains(id); payload=keep; }
    else if(id==0xbd) {
     if(length<3 || (b[p+6]&0xc0)!=0x80) throw new IOException("Unsupported private stream header.");
     int sub=p+9+b[p+8];
     if(sub>=p+6+length) throw new IOException("Invalid private stream payload.");
     int sid=b[sub];
     keep=plan.Audio.Contains(sid) || plan.Subtitles.Contains(sid); payload=keep;
    } else if(id>=0xe0 && id<=0xef) payload=true;
    else if(id==0xbe || id==0xbf) keep=false;
    else if(id!=0xbb) throw new IOException("Unsupported DVD stream ID " + id.ToString("X2") + ".");
    if(keep) output.Write(b,p,6+length);
    media=media || payload;
    p+=6+length;
   }
   if(!media) { output.Position=start; output.SetLength(start); }
  }
  public async Task<byte[]> ReadMovieChunkAsync(MoviePlan plan) {
   if(plan.SegmentIndex>=plan.Segments.Count) return null;
   var segment=plan.Segments[plan.SegmentIndex];
   ushort count=(ushort)Math.Min((long)TransferSectors,segment.Count-plan.Offset);
   uint lba=checked((uint)((ulong)segment.Start+(ulong)plan.Offset));
   var bytes=await ReadBackupAsync(lba,count).ConfigureAwait(false);
   byte[] filtered;
   using(var output=new MemoryStream(bytes.Length)) {
    for(int i=0;i<count;i++) WriteMovieSector(bytes,i*2048,plan,output);
    filtered=output.ToArray();
   }
   plan.Offset+=count; plan.ProcessedSectors+=count;
   if(plan.Offset==segment.Count) { plan.SegmentIndex++; plan.Offset=0; }
   return filtered;
  }
 }
}
