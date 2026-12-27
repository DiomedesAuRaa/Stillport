#include <libusb.h>
#include <stdio.h>
int main(void){
 libusb_init(NULL);
 libusb_device_handle *h=libusb_open_device_with_vid_pid(NULL,0x04a9,0x3323);
 if(!h)return 1;
 int r=libusb_claim_interface(h,0);
 puts(libusb_error_name(r));
 if(!r)libusb_release_interface(h,0);
 libusb_close(h); libusb_exit(NULL);
}
