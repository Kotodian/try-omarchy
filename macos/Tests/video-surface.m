#define main decoder_main
#include "../video/decode.m"
#undef main
#include <assert.h>

int main(void) {
    @autoreleasepool {
        int events[2];
        assert(!socketpair(AF_UNIX, SOCK_STREAM, 0, events));
        setenv("TRY_VIDEO_SOCKET", "test", 1);
        Stream stream = {.period = 33333, .visibility = -1, .events = events[0]};
        mach_port_t task = mach_task_self();
        assert(!mach_port_allocate(task, MACH_PORT_RIGHT_RECEIVE, &stream.port));
        assert(!mach_port_insert_right(task, stream.port, stream.port, MACH_MSG_TYPE_MAKE_SEND));
        CVPixelBufferRef image = NULL;
        NSDictionary *properties = @{(__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}};
        assert(!CVPixelBufferCreate(NULL, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                    (__bridge CFDictionaryRef)properties, &image));
        memset(stream.digest, 0x27, sizeof(stream.digest));
        assert(sendSurface(&stream, image, 0));
        char event;
        assert(recv(events[1], &event, 1, MSG_DONTWAIT) == 1 && event == 'F');
        close(events[0]);
        close(events[1]);
        struct {
            mach_msg_header_t header;
            uint8_t digest[16];
            mach_msg_max_trailer_t trailer;
        } msg;
        assert(!mach_msg(&msg.header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof(msg),
                         stream.port, 1000, MACH_PORT_NULL));
        assert(!memcmp(msg.digest, stream.digest, sizeof(msg.digest)));
        IOSurfaceRef received = IOSurfaceLookupFromMachPort(msg.header.msgh_remote_port);
        assert(received && IOSurfaceGetID(received) == IOSurfaceGetID(CVPixelBufferGetIOSurface(image)));
        assert(IOSurfaceGetPlaneCount(received) == 2);
        CFRelease(received);
        CVPixelBufferRelease(image);
        mach_msg_destroy(&msg.header);
        mach_port_destroy(task, stream.port);
        NSData *reply = [NSData dataWithContentsOfFile:@".try-surface.reply"];
        uint32_t expected[] = {0x31534656, 320, 180};
        assert(reply.length == 48 && !memcmp(reply.bytes, expected, sizeof(expected)));
        assert(!memcmp((const uint8_t *)reply.bytes + 44, &stream.period, 4));
        assert(!memcmp((const uint8_t *)reply.bytes + sizeof(expected), stream.digest, 32));
    }
    return 0;
}
