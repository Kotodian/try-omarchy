#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <xf86drm.h>
#include "video-sync.h"

struct sw_fence {
	unsigned int value;
	char name[32];
	int fd;
};

static int plane(int card)
{
	struct drm_mode_create_dumb create = { .width = 128, .height = 64, .bpp = 32 };
	int fd;

	assert(!ioctl(card, DRM_IOCTL_MODE_CREATE_DUMB, &create));
	assert(!drmPrimeHandleToFD(card, create.handle, DRM_CLOEXEC | DRM_RDWR, &fd));
	return fd;
}

static int completion(int timeline, unsigned int point)
{
	struct sw_fence fence = { .value = point, .name = "video" };
	assert(!ioctl(timeline, _IOWR('W', 0, struct sw_fence), &fence));
	return fence.fd;
}

static void advance(int timeline)
{
	unsigned int step = 1;
	assert(!ioctl(timeline, _IOW('W', 1, unsigned int), &step));
}

static void ready(int fd, int events, int expected)
{
	struct pollfd p = { .fd = fd, .events = events };
	assert(poll(&p, 1, 0) == expected);
	assert(!expected || (p.revents & events));
}

int main(void)
{
	int dev = open("/dev/try-omarchy-video-sync", O_RDWR);
	int card = open("/dev/dri/card0", O_RDWR);
	int timeline = open("/sys/kernel/debug/sync/sw_sync", O_RDWR);
	int second = open("/sys/kernel/debug/sync/sw_sync", O_RDWR);
	assert(dev >= 0 && card >= 0 && timeline >= 0 && second >= 0);
	int y = plane(card), uv = plane(card), other = plane(card);
	struct try_video_frame frame = { y, y, completion(timeline, 1) };
	assert(ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame) == -1 && errno == EINVAL);
	frame.uv_fd = uv;
	close(frame.completion_fd);
	frame.completion_fd = card;
	assert(ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame) == -1 && errno == EINVAL);
	frame.completion_fd = completion(timeline, 1);
	assert(!ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame));
	ready(y, POLLIN, 0);
	ready(uv, POLLIN, 0);
	frame.completion_fd = completion(timeline, 2);
	frame.y_fd = other;
	assert(ioctl(dev, TRY_VIDEO_BEGIN_READ, &frame) == -1 && errno == EBUSY);
	ready(other, POLLOUT, 1);
	frame.y_fd = y;
	advance(timeline);
	assert(!ioctl(dev, TRY_VIDEO_BEGIN_READ, &frame));
	ready(y, POLLIN, 1);
	ready(uv, POLLIN, 1);
	ready(y, POLLOUT, 0);
	ready(uv, POLLOUT, 0);
	frame.completion_fd = completion(second, 1);
	assert(!ioctl(dev, TRY_VIDEO_BEGIN_READ, &frame));
	frame.completion_fd = completion(timeline, 3);
	assert(ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame) == -1 && errno == EBUSY);
	advance(timeline);
	assert(ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame) == -1 && errno == EBUSY);
	advance(second);
	assert(!ioctl(dev, TRY_VIDEO_BEGIN_WRITE, &frame));
	advance(timeline);
	ready(y, POLLOUT, 1);
	ready(uv, POLLOUT, 1);
	puts("VirtIO-GPU two-plane writer and reader fences passed");
	return 0;
}
