#include <linux/compat.h>
#include <linux/dma-fence-unwrap.h>
#include <linux/dma-resv.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/sync_file.h>
#include <linux/virtio_dma_buf.h>
#include "video-sync.h"

static int reserve_frame(struct dma_resv *y, struct dma_resv *uv,
			 struct dma_fence *completion, bool write)
{
	enum dma_resv_usage dependency = dma_resv_usage_rw(write);
	enum dma_resv_usage usage = write ? DMA_RESV_USAGE_WRITE : DMA_RESV_USAGE_READ;
	struct dma_fence_unwrap cursor;
	struct dma_fence *fence;
	unsigned int count = 0;
	int ret;

	dma_fence_unwrap_for_each(fence, &cursor, completion)
		count++;
	if (!count)
		return -EINVAL;
	if (!dma_resv_trylock(y))
		return -EAGAIN;
	if (!dma_resv_trylock(uv)) {
		dma_resv_unlock(y);
		return -EAGAIN;
	}
	ret = -EBUSY;
	if (!dma_resv_test_signaled(y, dependency) ||
	    !dma_resv_test_signaled(uv, dependency))
		goto unlock;
	ret = dma_resv_reserve_fences(y, count);
	if (ret)
		goto unlock;
	ret = dma_resv_reserve_fences(uv, count);
	if (ret)
		goto unlock;
	dma_fence_unwrap_for_each(fence, &cursor, completion) {
		dma_resv_add_fence(y, fence, usage);
		dma_resv_add_fence(uv, fence, usage);
	}
unlock:
	dma_resv_unlock(uv);
	dma_resv_unlock(y);
	return ret;
}

static bool video_plane(struct dma_buf *buf)
{
	return is_virtio_dma_buf(buf) && !strcmp(buf->exp_name, "virtio_gpu");
}

static long video_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct try_video_frame frame;
	struct dma_fence *completion;
	struct dma_buf *y, *uv;
	int ret;

	if (cmd != TRY_VIDEO_BEGIN_WRITE && cmd != TRY_VIDEO_BEGIN_READ)
		return -ENOTTY;
	if (copy_from_user(&frame, (void __user *)arg, sizeof(frame)))
		return -EFAULT;
	y = dma_buf_get(frame.y_fd);
	if (IS_ERR(y))
		return PTR_ERR(y);
	uv = dma_buf_get(frame.uv_fd);
	if (IS_ERR(uv)) {
		ret = PTR_ERR(uv);
		goto put_y;
	}
	ret = -EINVAL;
	if (!video_plane(y) || !video_plane(uv) || y->resv == uv->resv)
		goto put_uv;
	completion = sync_file_get_fence(frame.completion_fd);
	if (!completion)
		goto put_uv;
	ret = reserve_frame(y->resv, uv->resv, completion, cmd == TRY_VIDEO_BEGIN_WRITE);
	dma_fence_put(completion);
put_uv:
	dma_buf_put(uv);
put_y:
	dma_buf_put(y);
	return ret;
}

static const struct file_operations video_ops = {
	.owner = THIS_MODULE,
	.unlocked_ioctl = video_ioctl,
	.compat_ioctl = compat_ptr_ioctl,
};

static struct miscdevice video_sync = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "try-omarchy-video-sync",
	.fops = &video_ops,
};

module_misc_device(video_sync);
MODULE_IMPORT_NS("DMA_BUF");
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Try Omarchy two-plane VirtIO-GPU frame synchronization");
