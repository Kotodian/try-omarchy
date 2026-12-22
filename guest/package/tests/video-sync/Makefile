check: check.c ../../try-omarchy/video-sync/video-sync.h
	$(CC) -Wall -Wextra -Werror -I../../try-omarchy/video-sync $$(pkg-config --cflags libdrm) check.c -o check-video $$(pkg-config --libs libdrm)
	./check-video
.PHONY: check
