#include <cerrno>
#include <climits>
#include <cstring>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include <chrono>
#include <memory>
#include <string>
#include <utility>

#include <android-base/file.h>
#include <android-base/unique_fd.h>
#include <log/log.h>
#include <libdm/dm.h>

using namespace android::dm;
using android::base::unique_fd;
using std::string;

#define NAME_PL_A  "pl_a"
#define NAME_PL_B  "pl_b"
#define EMMC_PL_A  "/dev/block/mmcblk0boot0"
#define EMMC_PL_B  "/dev/block/mmcblk0boot1"
#define EMMC_DEV   "/sys/class/block/mmcblk0boot0/uevent"
#define UFS_PL_A   "/dev/block/sda"
#define UFS_PL_B   "/dev/block/sdb"
#define LINK_PL_A  "/dev/block/by-name/preloader_raw_a"
#define LINK_PL_B  "/dev/block/by-name/preloader_raw_b"
#define LINK1_PL_A "/dev/block/platform/bootdevice/by-name/preloader_raw_a"
#define LINK1_PL_B "/dev/block/platform/bootdevice/by-name/preloader_raw_b"
#define DM_BLK_SIZE (512)

#define UFSHEAD   "UFS"
#define EMMCHEAD  "EMMC"
#define COMBOHEAD "COMB"
#define UFSHSZ    (0x1000)

static int create_dm(const char *device, const char *name, string *path, int start_blk, int blk_cnt) {
    DmTable table;
    std::unique_ptr<DmTarget> target;

    if (device == nullptr || name == nullptr || path == nullptr || start_blk < 0 || blk_cnt <= 0) {
        ALOGE("%s received invalid device-mapper arguments", __func__);
        return 1;
    }

    DeviceMapper& dm = DeviceMapper::Instance();
    // This binary is invoked by both the post-fs action and the init service.
    // Reuse an existing mapper instead of treating the second invocation as a
    // failure.
    if (dm.GetDmDevicePathByName(name, path)) {
        ALOGI("Device-mapper device %s already exists at %s", name, path->c_str());
        return 0;
    }

    ALOGI("Creating device-mapper device %s from %s (start=%d, blocks=%d)",
          name, device, start_blk, blk_cnt);
    target = std::make_unique<DmTargetLinear>(0, blk_cnt, device, start_blk);
    if (!table.AddTarget(std::move(target))) {
        ALOGE("Add target fail(%s)", strerror(errno));
        return 1;
    }
    if (!dm.CreateDevice(name, table, path, std::chrono::milliseconds(500))) {
        ALOGE("Create %s on %s fail(%s)", name, device, strerror(errno));
        return 1;
    }
    ALOGI("Created %s at %s", name, path->c_str());
    return 0;
}

static bool create_pl_link(const string& link, const string& devpath)
{
    std::string link_path;

    if (android::base::Readlink(link, &link_path)) {
        if (link_path == devpath) {
            return true;
        }
        ALOGI("Replacing symlink %s (currently points to %s)", link.c_str(), link_path.c_str());
        if (!android::base::RemoveFileIfExists(link)) {
            ALOGE("Cannot remove symlink %s (%s)", link.c_str(), strerror(errno));
            return false;
        }
    }

    if (symlink(devpath.c_str(), link.c_str())) {
        ALOGE("Failed to symlink %s to %s (%s)", devpath.c_str(), link.c_str(), strerror(errno));
        return false;
    }
    return true;
}

static bool create_pl_path() {
    int start_blk;
    int blk_cnt;
    bool is_emmc;
    off_t pl_size;
    char header_desc[5] = {};
    string path_a, path_b;
    if (!access(EMMC_DEV, F_OK)) {
        is_emmc = true;
    } else {
        is_emmc = false;
    }

    const char* device_a = is_emmc ? EMMC_PL_A : UFS_PL_A;
    const char* device_b = is_emmc ? EMMC_PL_B : UFS_PL_B;
    unique_fd fd(open(device_a, O_RDONLY | O_CLOEXEC));
    if (fd.get() < 0) {
        ALOGE("Cannot open %s (%s)", device_a, strerror(errno));
        return false;
    }

    pl_size = lseek(fd.get(), 0, SEEK_END);
    if (pl_size < 0) {
        ALOGE("lseek fail (%s)", strerror(errno));
        return false;
    }
    if (pl_size % DM_BLK_SIZE != 0) {
        ALOGE("Preloader size %lld is not aligned to %d-byte sectors",
              static_cast<long long>(pl_size), DM_BLK_SIZE);
        return false;
    }

    ALOGI("Preloader device type: %s, size: %lld",
          is_emmc ? "eMMC" : "UFS", static_cast<long long>(pl_size));
    const off_t sector_count = pl_size / DM_BLK_SIZE;
    if (sector_count > INT_MAX) {
        ALOGE("Preloader is too large for the device-mapper table (%lld sectors)",
              static_cast<long long>(sector_count));
        return false;
    }
    blk_cnt = static_cast<int>(sector_count);

    if (lseek(fd.get(), 0, SEEK_SET) != 0) {
        ALOGE("lseek to header failed (%s)", strerror(errno));
        return false;
    }
    ssize_t bytes_read = read(fd.get(), header_desc, sizeof(header_desc));
    if (bytes_read != static_cast<ssize_t>(sizeof(header_desc))) {
        ALOGE("Failed to read the complete preloader header (%zd/%zu bytes): %s",
              bytes_read, sizeof(header_desc), bytes_read < 0 ? strerror(errno) : "short read");
        return false;
    }

    header_desc[sizeof(header_desc)-1] = 0;
    if (!strncmp(header_desc, EMMCHEAD, strlen(EMMCHEAD))) {
        start_blk = 0x800 / DM_BLK_SIZE;
    } else if (!strncmp(header_desc, UFSHEAD, strlen(UFSHEAD))
        || !strncmp(header_desc, COMBOHEAD, strlen(COMBOHEAD))) {
        start_blk = UFSHSZ / DM_BLK_SIZE;
    } else {
        ALOGE("Invalid header %s", header_desc);
        return false;
    }
    if (blk_cnt <= start_blk) {
        ALOGE("Preloader is too small for its %d-sector header (total sectors: %d)",
              start_blk, blk_cnt);
        return false;
    }
    blk_cnt -= start_blk;
    if (create_dm(device_a, NAME_PL_A, &path_a, start_blk, blk_cnt) != 0) {
        ALOGE("Cannot create device-mapper device %s from %s", NAME_PL_A, device_a);
        return false;
    }
    if (create_dm(device_b, NAME_PL_B, &path_b, start_blk, blk_cnt) != 0) {
        ALOGE("Cannot create device-mapper device %s from %s", NAME_PL_B, device_b);
        // Keep the first mapping: it may have existed before this invocation,
        // and a later retry can reuse it and finish creating the second map.
        return false;
    }

    if (!create_pl_link(LINK_PL_A, path_a) ||
        !create_pl_link(LINK_PL_B, path_b) ||
        !create_pl_link(LINK1_PL_A, path_a) ||
        !create_pl_link(LINK1_PL_B, path_b)) {
        ALOGE("Failed to create one or more preloader symlinks");
        return false;
    }

    return true;
}

int main(void) {
    if (!create_pl_path()) {
        ALOGE("Failed to prepare preloader device-mapper paths");
        return 1;
    }

    // This device-specific helper exposes raw preloader ranges through
    // device-mapper; it does not rewrite preloader contents.
    return 0;
}
