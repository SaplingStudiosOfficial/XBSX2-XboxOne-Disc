cat > v4-opt.patch <<'PATCH'
--- a/pcsx2/CDVD/CDVDdiscThread.cpp
+++ b/pcsx2/CDVD/CDVDdiscThread.cpp
@@ -4,7 +4,9 @@
 #include "CDVDdiscReader.h"
 #include "CDVD/CDVD.h"
 
+#include <algorithm>
 #include <atomic>
+#include <chrono>
 #include <condition_variable>
 #include <cstring>
 #include <limits>
@@ -23,11 +25,10 @@
 	u8 data[2352 * sectors_per_read];
 };
 
-u32 g_last_sector_block_lsn;
+std::atomic<u32> g_last_sector_block_lsn{0};
 
 static std::thread s_thread;
 
-static std::mutex s_notify_lock;
 static std::condition_variable s_notify_cv;
 static std::mutex s_request_lock;
 static std::queue<u32> s_request_queue;
@@ -75,14 +76,15 @@
 	return Cache[entry].lsn == lsn;
 }
 
-static bool cdvdCacheFetch(u32 lsn, u8* data)
+// Copy just the sector-sized slice consumed by the caller, not the entire block.
+static bool cdvdCacheFetch(u32 lsn, u8* data, u32 offset)
 {
 	std::lock_guard<std::mutex> guard(s_cache_lock);
 	u32 entry = cdvdSectorHash(lsn);
 
 	if (Cache[entry].lsn == lsn)
 	{
-		memcpy(data, Cache[entry].data, 2352 * sectors_per_read);
+		memcpy(data + offset, Cache[entry].data + offset, 2352);
 		return true;
 	}
 	//printf("NOT IN CACHE\n");
@@ -100,7 +102,10 @@
 
 static bool cdvdReadBlockOfSectors(u32 sector, u8* data)
 {
-	u32 count = std::min(sectors_per_read, src->GetSectorCount() - sector);
+	const u32 total = src->GetSectorCount();
+	if (sector >= total)
+		return false;
+	u32 count = std::min(sectors_per_read, total - sector);
 	const s32 media = src->GetMediaType();
 
 	// TODO: Is it really necessary to retry if it fails? I'm not sure the
@@ -139,6 +144,7 @@
 			disc_has_changed = true;
 			curDiskType = CDVD_TYPE_NODISC;
 			curTrayStatus = CDVD_TRAY_OPEN;
+			cdvdCacheReset();
 			cdvdCallNewDiscCB();
 		}
 	}
@@ -169,20 +175,36 @@
 	u32 prefetches_left = 0;
 
 	printf(" * CDVD: IO thread started...\n");
-	std::unique_lock<std::mutex> guard(s_notify_lock);
+	// The Xbox status check is a synchronous drive command. Poll at a bounded
+	// interval rather than before every 32 KB block; a failed read forces a poll.
+	using Clock = std::chrono::steady_clock;
+	auto next_poll = Clock::time_point::min();
+	bool not_ready = false;
 
 	while (cdvd_is_open)
 	{
-		if (cdvdUpdateDiscStatus())
-		{
-			// Need to sleep some to avoid an aggressive spin that sucks the cpu dry.
-			s_notify_cv.wait_for(guard, std::chrono::milliseconds(10));
+		if (Clock::now() >= next_poll)
+		{
+			not_ready = cdvdUpdateDiscStatus();
+			next_poll = Clock::now() + std::chrono::milliseconds(250);
+		}
+		if (not_ready)
+		{
 			prefetches_left = 0;
+			std::unique_lock<std::mutex> lock(s_request_lock);
+			s_notify_cv.wait_until(lock, next_poll, [] { return !cdvd_is_open.load(); });
 			continue;
 		}
 
 		if (prefetches_left == 0)
-			s_notify_cv.wait_for(guard, std::chrono::milliseconds(250));
+		{
+			// Use the same mutex as the producer, so a queued request cannot
+			// lose its notification and wait for the 250 ms idle timeout.
+			std::unique_lock<std::mutex> lock(s_request_lock);
+			s_notify_cv.wait_until(lock, next_poll, [] {
+				return !cdvd_is_open.load() || !s_request_queue.empty();
+			});
+		}
 
 		// check again to make sure we're not done here...
 		if (!cdvd_is_open)
@@ -209,7 +231,7 @@
 
 			--prefetches_left;
 
-			u32 next_prefetch_lsn = g_last_sector_block_lsn + sectors_per_read;
+			u32 next_prefetch_lsn = g_last_sector_block_lsn.load(std::memory_order_relaxed) + sectors_per_read;
 			request_lsn = next_prefetch_lsn;
 		}
 
@@ -224,6 +246,7 @@
 			{
 				// If the read fails, further reads are likely to fail too.
 				prefetches_left = 0;
+				next_poll = Clock::time_point::min();
 				continue;
 			}
 		}
@@ -234,7 +257,7 @@
 			continue;
 
 		// Prefetch
-		u32 next_prefetch_lsn = g_last_sector_block_lsn + sectors_per_read;
+		u32 next_prefetch_lsn = g_last_sector_block_lsn.load(std::memory_order_relaxed) + sectors_per_read;
 		if (next_prefetch_lsn >= src->GetSectorCount())
 		{
 			prefetches_left = 0;
@@ -253,16 +276,23 @@
 {
 	if (cdvd_is_open == false)
 	{
-		cdvd_is_open = true;
+		cdvdCacheReset();
+		{
+			std::lock_guard<std::mutex> lock(s_request_lock);
+			s_request_queue = decltype(s_request_queue)();
+			cdvd_is_open = true;
+		}
+		g_last_sector_block_lsn = 0;
 		s_thread = std::thread(cdvdThread);
 	}
-
-	cdvdCacheReset();
 }
 
 void cdvdStopThread()
 {
-	cdvd_is_open = false;
+	{
+		std::lock_guard<std::mutex> lock(s_request_lock);
+		cdvd_is_open = false;
+	}
 	s_notify_cv.notify_one();
 	if (s_thread.joinable())
 		s_thread.join();
@@ -294,7 +324,8 @@
 	// Align to cache block
 	u32 sector_block = sector & ~(sectors_per_read - 1);
 
-	if (!cdvdCacheFetch(sector_block, buffer))
+	const u32 cache_offset = (src->GetMediaType() >= 0 ? 2048 : 2352) * (sector - sector_block);
+	if (!cdvdCacheFetch(sector_block, buffer, cache_offset))
 		if (cdvdReadBlockOfSectors(sector_block, buffer))
 			cdvdCacheUpdate(sector_block, buffer);
 
@@ -333,7 +364,8 @@
 	// Align to cache block
 	u32 sector_block = sector & ~(sectors_per_read - 1);
 
-	if (!cdvdCacheFetch(sector_block, data))
+	const u32 cache_offset = (src->GetMediaType() >= 0 ? 2048 : 2352) * (sector - sector_block);
+	if (!cdvdCacheFetch(sector_block, data, cache_offset))
 	{
 		if (cdvdReadBlockOfSectors(sector_block, data))
 			cdvdCacheUpdate(sector_block, data);
--- a/pcsx2/CDVD/CDVDdiscReader.cpp
+++ b/pcsx2/CDVD/CDVDdiscReader.cpp
@@ -10,6 +10,7 @@
 
 #include "fmt/format.h"
 
+#include <atomic>
 #include <condition_variable>
 #include <mutex>
 #include <thread>
@@ -120,7 +121,7 @@
 
 std::unique_ptr<IOCtlSrc> src;
 
-extern u32 g_last_sector_block_lsn;
+extern std::atomic<u32> g_last_sector_block_lsn;
 
 ///////////////////////////////////////////////////////////////////////////////
 // keepAliveThread throws a read event regularly to prevent drive spin down  //
@@ -138,9 +139,9 @@
 
 		//printf(" * keepAliveThread: polling drive.\n");
 		if (src->GetMediaType() >= 0)
-			src->ReadSectors2048(g_last_sector_block_lsn, 1, throwaway);
+			src->ReadSectors2048(g_last_sector_block_lsn.load(std::memory_order_relaxed), 1, throwaway);
 		else
-			src->ReadSectors2352(g_last_sector_block_lsn, 1, throwaway);
+			src->ReadSectors2352(g_last_sector_block_lsn.load(std::memory_order_relaxed), 1, throwaway);
 	}
 
 	printf(" * CDVD: KeepAlive thread finished.\n");
PATCH
git apply --check v4-opt.patch
git apply v4-opt.patch
git diff --check
git diff --stat
git diff -- pcsx2/CDVD/CDVDdiscThread.cpp pcsx2/CDVD/CDVDdiscReader.cpp
