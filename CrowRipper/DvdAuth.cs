using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace CrowRipper {
 sealed partial class OpticalReader {
  static class CssNative {
   [DllImport("CrowCss.dll", CallingConvention=CallingConvention.Cdecl)]
   internal static extern int CrowCryptKey(int type,int variant,byte[] challenge,[Out] byte[] key);
   [DllImport("CrowCss.dll", CallingConvention=CallingConvention.Cdecl)]
   internal static extern int CrowDiscKey(byte[] encrypted,[Out] byte[] key);
   [DllImport("CrowCss.dll", CallingConvention=CallingConvention.Cdecl)]
   internal static extern int CrowTitleKey(byte[] disc,byte[] encrypted,[Out] byte[] key);
   [DllImport("CrowCss.dll", CallingConvention=CallingConvention.Cdecl)]
   internal static extern int CrowUnscrambleBlocks(byte[] key,[In,Out] byte[] data,int first,int count);
  }
  static byte[] KeyCommand(byte opcode,int format,int agid,int length) {
   var cdb = new byte[12]; cdb[0]=opcode;
   cdb[8]=(byte)(length>>8); cdb[9]=(byte)length;
   cdb[10]=(byte)((agid<<6)|format); return cdb;
  }
  static byte[] ReverseField(byte[] response,int count) {
   var result=new byte[count];
   for(int i=0;i<count;i++) result[i]=response[4+count-1-i];
   return result;
  }
  static byte[] KeyPayload(byte[] key) {
   var payload=new byte[key.Length == 10 ? 16 : 12];
   payload[0]=(byte)((payload.Length-2)>>8); payload[1]=(byte)(payload.Length-2);
   for(int i=0;i<key.Length;i++) payload[4+i]=key[key.Length-1-i];
   return payload;
  }
  public async Task<string> TestDvdAuthenticationAsync() {
   int agid=-1; string stage="Request AGID";
   var secrets=new System.Collections.Generic.List<byte[]>();
   try {
    var allocation=await CommandAsync(KeyCommand(0xa4,0,0,8),8);
    agid=(allocation[7]>>6)&3;
    stage="Send host challenge";
    var challenge=new byte[10]; for(int i=0;i<10;i++) challenge[i]=(byte)i;
    secrets.Add(challenge);
    var payload=KeyPayload(challenge); secrets.Add(payload);
    await CommandAsync(KeyCommand(0xa3,1,agid,payload.Length),payload.Length,payload);
    stage="Read drive key 1";
    var key1=ReverseField(await CommandAsync(KeyCommand(0xa4,2,agid,12),12),5);
    secrets.Add(key1);
    int variant=-1;
    var check=new byte[5]; secrets.Add(check);
    for(int i=0;i<32;i++) {
     if(CssNative.CrowCryptKey(0,i,challenge,check)!=0) throw new Exception("CSS primitive failed.");
     bool equal=true; for(int j=0;j<5;j++) if(check[j]!=key1[j]) equal=false;
     if(equal) { variant=i; break; }
    }
    if(variant<0) throw new Exception("Drive response did not match a CSS variant.");
    stage="Read drive challenge";
    var driveChallenge=ReverseField(await CommandAsync(KeyCommand(0xa4,1,agid,16),16),10);
    secrets.Add(driveChallenge);
    var key2=new byte[5]; secrets.Add(key2);
    if(CssNative.CrowCryptKey(1,variant,driveChallenge,key2)!=0) throw new Exception("CSS primitive failed.");
    stage="Send host key 2";
    var answer=KeyPayload(key2); secrets.Add(answer);
    await CommandAsync(KeyCommand(0xa3,3,agid,answer.Length),answer.Length,answer);
    stage="Read and verify disc key";
    var busChallenge=new byte[10]; secrets.Add(busChallenge);
    Array.Copy(key1,0,busChallenge,0,5); Array.Copy(key2,0,busChallenge,5,5);
    var busKey=new byte[5]; secrets.Add(busKey);
    if(CssNative.CrowCryptKey(2,variant,busChallenge,busKey)!=0) throw new Exception("CSS primitive failed.");
    var discCommand=new byte[12]; discCommand[0]=0xad; discCommand[7]=2;
    discCommand[8]=0x08; discCommand[9]=0x04; discCommand[10]=(byte)(agid<<6);
    var discResponse=await CommandAsync(discCommand,2052); secrets.Add(discResponse);
    stage="Check authentication status after disc-key read";
    var asf=await CommandAsync(KeyCommand(0xa4,5,0,8),8);
    if((asf[7]&1)==0) throw new Exception("Drive reported ASF=0 after disc-key read.");
    var encryptedDisc=new byte[2048]; secrets.Add(encryptedDisc);
    for(int i=0;i<encryptedDisc.Length;i++) encryptedDisc[i]=(byte)(discResponse[4+i]^busKey[4-(i%5)]);
    var discKey=new byte[5]; secrets.Add(discKey);
    if(CssNative.CrowDiscKey(encryptedDisc,discKey)!=0) throw new Exception("libdvdcss could not verify the disc key.");
    stage="Read sector 432 after authentication";
    var sector=await ReadBlockAsync(432,1); secrets.Add(sector);
    return "CSS authentication and disc key verification succeeded. Sector 432 is readable. Full movie backup remains unverified.";
   } catch(Exception ex) {
    return "CSS test stopped at " + stage + ": 0x" + ex.HResult.ToString("X8") + " " + ex.Message;
   } finally {
    if(agid>=0) {
     try { await CommandAsync(KeyCommand(0xa4,0x3f,agid,0),0); }
     catch(Exception) { System.Diagnostics.Debug.WriteLine("DVD AGID release failed."); }
    }
    foreach(var bytes in secrets) Array.Clear(bytes,0,bytes.Length);
   }
  }
 }
}
