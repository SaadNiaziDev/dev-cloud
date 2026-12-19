// Read on the main queue so completion and streaming callbacks are ordered.
#import <Foundation/Foundation.h>
#import <sys/ioctl.h>
#import <unistd.h>

static void DrainTaskOutput(NSFileHandle *reader, void (^receive)(NSData *)) {
    int available = 0;
    if (ioctl(reader.fileDescriptor, FIONREAD, &available) != 0 || available <= 0) return;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)available];
    ssize_t count;
    do { count = read(reader.fileDescriptor, data.mutableBytes, data.length); }
    while (count < 0 && errno == EINTR);
    if (count > 0) {
        data.length = (NSUInteger)count;
        receive(data);
    }
}

static dispatch_source_t WatchTaskOutput(NSFileHandle *reader, void (^receive)(NSData *)) {
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, reader.fileDescriptor, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        if (dispatch_source_get_data(source) == 0) dispatch_source_cancel(source);
        else DrainTaskOutput(reader, receive);
    });
    dispatch_resume(source);
    return source;
}
