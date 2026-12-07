cat > sse4-test.patch <<'PATCH'
--- a/pcsx2-uwp/Package.appxmanifest
+++ b/pcsx2-uwp/Package.appxmanifest
@@ -6,13 +6,13 @@
   IgnorableNamespaces="uap rescap">
 
 	<Identity
-	  Name="GamerDad.XBSX2ForGameVault"
-	  Publisher="CN=GamerDad"
+	  Name="LocalTest.CrowPS2HailMary"
+	  Publisher="CN=CrowPS2-V610-LocalTest"
 	  Version="2.0.9.23" />
 
 	<Properties>
-		<DisplayName>Game Vault · PS2 (XBSX2)</DisplayName>
-		<PublisherDisplayName>Skitzelles</PublisherDisplayName>
+		<DisplayName>CrowPS2 Hail Mary</DisplayName>
+		<PublisherDisplayName>Local Test Build</PublisherDisplayName>
 		<Logo>Assets\StoreLogo.png</Logo>
 	</Properties>
 
@@ -34,7 +34,7 @@
 		  EntryPoint="pcsx2_uwp.App">
 
 			<uap:VisualElements
-			  DisplayName="Game Vault · PS2 (XBSX2)"
+			  DisplayName="CrowPS2 Hail Mary"
 			  Description="XBSX2 (PlayStation 2 emulator by SternXD, based on PCSX2) built for Game Vault: plays from any USB drive and from the console's disc drive"
 			  Square150x150Logo="Assets\Square150x150Logo.png"
 			  Square44x44Logo="Assets\Square44x44Logo.png"
@@ -49,7 +49,7 @@
 			<Extensions>
 				<uap:Extension Category="windows.protocol">
 					<!-- its own link name, so it never competes with the original XBSX2 for "xbsx2:" -->
-					<uap:Protocol Name="gamevault-xbsx2" />
+					<uap:Protocol Name="crowps2-hail-mary" />
 				</uap:Extension>
 			</Extensions>
 
--- a/pcsx2/ImGui/FullscreenUI.cpp
+++ b/pcsx2/ImGui/FullscreenUI.cpp
@@ -1543,13 +1543,11 @@
 		{
 			DoStartFile();
 		}
-#ifndef WINRT_XBOX // XBox/UWP: No disc support
 		if (HorizontalMenuSvgItem("fullscreenui/drive-cdrom.svg", FSUI_CSTR("Start Disc"),
-				FSUI_CSTR("Start a game from a disc in your PC's DVD drive.")))
+				FSUI_CSTR("Start a game from a disc in your DVD drive.")))
 		{
 			DoStartDisc();
 		}
-#endif // !WINRT_XBOX
 		if (HorizontalMenuSvgItem("fullscreenui/start-bios.svg", FSUI_CSTR("Start BIOS"),
 				FSUI_CSTR("Start the console without any disc inserted.")))
 		{
PATCH
git apply --check --ignore-whitespace sse4-test.patch
git apply --ignore-whitespace sse4-test.patch
