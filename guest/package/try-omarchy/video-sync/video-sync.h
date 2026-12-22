#ifndef TRY_OMARCHY_VIDEO_SYNC_H
#define TRY_OMARCHY_VIDEO_SYNC_H

#include <linux/ioctl.h>
#include <linux/types.h>

struct try_video_frame {
	__s32 y_fd;
	__s32 uv_fd;
	__s32 completion_fd;
};

#define TRY_VIDEO_BEGIN_WRITE _IOW('T', 0xe0, struct try_video_frame)
#define TRY_VIDEO_BEGIN_READ  _IOW('T', 0xe1, struct try_video_frame)

#endif
