# CrowRipper

A standalone Xbox Developer Mode UWP project with a controller-friendly dark interface. It enumerates optical device interfaces and removable storage, then attempts to copy 2048-byte data sectors to an ISO on the selected drive. It writes to a temporary file and removes that file on cancellation or failure when possible.

## Scope and limitations

This is an experimental source build. It has not been compiled with Visual Studio or run on an Xbox. The optical capability and Windows.Devices.Custom are used to request access. Xbox may hide the internal drive, reject the SCSI request, or deny access even in Developer Mode. The app reports the failure in its status area. The Windows API documentation alone does not establish that the Xbox optical driver accepts these requests.

Only unencrypted, readable data discs with 2048-byte sectors are targeted. Commercial movie decryption, DVD video conversion, audio CDs, raw CD sectors, multi-session handling, and error recovery are not implemented. An ISO of encrypted content would remain encrypted. FAT32 has a 4 GiB file size limit. Use a supported USB storage format with enough free space. Use media you have permission to copy.

## Build in Visual Studio

1. On Windows install Visual Studio 2022 with Universal Windows Platform development and the Windows 10 SDK 10.0.19041.0. Open CrowRipper.sln and restore NuGet packages.
2. Select Release and x64. In project properties, use the packaging/signing settings to create a test certificate whose subject matches CN=CrowRipperDev in Package.appxmanifest, or change both to match your certificate.
3. Use Project > Publish > Create App Packages, select sideloading, and create the x64 package. Keep the generated dependencies alongside it.
4. In Xbox Dev Home, enable remote access if needed. Open the console's Xbox Device Portal from your PC and install the generated app package with its dependencies. Use the package signing certificate as required by your deployment setup.
5. Insert a data disc, connect USB storage and launch CrowRipper. Select the optical drive and destination, enter a name and choose Start rip.

If no optical drive appears, or opening it fails, capture the status text and Xbox model. The console may not expose the device to this app. No raw drive access workaround is included. If USB enumeration is empty, check the drive is recognized by Xbox and available for app file storage.

## API references

- https://learn.microsoft.com/en-us/uwp/api/windows.devices.custom.customdevice
- https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/app-capability-declarations
- https://learn.microsoft.com/en-us/uwp/api/windows.storage.knownfolders.removabledevices
- https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntddscsi/ni-ntddscsi-ioctl_scsi_pass_through
