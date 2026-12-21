check: share
	VK_DRIVER_FILES=/usr/share/vulkan/icd.d/virtio_icd.json timeout -k 2 20 ./share

share: share.c
	$(CC) $(CPPFLAGS) -Wall -Wextra -Werror $< -lvulkan -o $@
