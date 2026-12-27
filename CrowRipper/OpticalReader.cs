using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Windows.Devices.Custom;
using Windows.Devices.Enumeration;
using Windows.Security.Cryptography;

namespace CrowRipper {
 // Windows x64 SCSI_PASS_THROUGH with inline sense and data buffers.
 // Device access is subject to the console's device broker and driver policy.
 sealed class OpticalReader : IDisposable {
  public static readonly string Selector = CustomDevice.GetDeviceSelector(
   new Guid("53F56308-B6BF-11D0-94F2-00A0C91EFB8B"));
  const int Header = 56, Sense = 32, Data = Header + Sense;
  CustomDevice device;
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
  async Task<byte[]> CommandAsync(byte[] cdb, int size) {
   var b = new byte[checked(Data + size)];
   U16(b,0,Header); b[6]=(byte)cdb.Length; b[7]=Sense; b[8]=1;
   U32(b,12,(uint)size); U32(b,16,30); U32(b,24,Data); U32(b,32,Header);
   Array.Copy(cdb,0,b,36,cdb.Length);
   var input = CryptographicBuffer.CreateFromByteArray(b);
   var output = CryptographicBuffer.CreateFromByteArray(new byte[b.Length]);
   uint returned = await device.SendIOControlAsync(control, input, output);
   if (returned < Data + size) throw new IOException("The drive returned a short SCSI response.");
   CryptographicBuffer.CopyToByteArray(output, out byte[] result);
   if (result.Length < Data) throw new IOException("The drive returned a short SCSI response.");
   if (result[2] != 0) throw new IOException("Drive reported SCSI status " + result[2] +
    ". The disc may be absent, unreadable or protected.");
   uint actual = BitConverter.ToUInt32(result,12);
   if (actual != size || result.Length < Data + size)
    throw new IOException("The drive returned an incomplete data block.");
   var payload = new byte[size]; Array.Copy(result,Data,payload,0,size); return payload;
  }
  public async Task<long> GetSectorCountAsync() {
   var b = await CommandAsync(new byte[]{0x25,0,0,0,0,0,0,0,0,0},8);
   uint last = Be32(b,0), sectorSize = Be32(b,4);
   if (sectorSize != 2048 || last == uint.MaxValue)
    throw new IOException("Only 2048-byte data discs within READ(10) capacity are supported.");
   return (long)last + 1;
  }
  public Task<byte[]> ReadAsync(uint lba, ushort sectors) {
   var cdb = new byte[10]; cdb[0]=0x28;
   cdb[2]=(byte)(lba>>24); cdb[3]=(byte)(lba>>16);
   cdb[4]=(byte)(lba>>8); cdb[5]=(byte)lba;
   cdb[7]=(byte)(sectors>>8); cdb[8]=(byte)sectors;
   return CommandAsync(cdb,checked(sectors*2048));
  }
  public void Dispose() { device = null; }
 }
}
