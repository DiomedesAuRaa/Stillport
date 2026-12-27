#import <ImageCaptureCore/ImageCaptureCore.h>
@interface Probe:NSObject<ICDeviceBrowserDelegate, ICCameraDeviceDelegate>
@end
@implementation Probe
-(void)deviceBrowser:(ICDeviceBrowser*)b didAddDevice:(ICDevice*)d moreComing:(BOOL)m{
 NSLog(@"%@",d.name);
 if(d.usbVendorID==0x4a9){ d.delegate=self; [d requestOpenSession]; }
}
-(void)deviceBrowser:(ICDeviceBrowser*)b didRemoveDevice:(ICDevice*)d moreGoing:(BOOL)m{}
-(void)device:(ICDevice*)d didOpenSessionWithError:(NSError*)e{NSLog(@"open %@",e);}
-(void)device:(ICDevice*)d didCloseSessionWithError:(NSError*)e{exit(0);}
-(void)didRemoveDevice:(ICDevice*)d{exit(1);}
-(void)deviceDidBecomeReadyWithCompleteContentCatalog:(ICCameraDevice*)d {
 NSArray *a=[d.mediaFiles sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"fileSize" ascending:NO]]];
 NSLog(@"%lu files",a.count);
 for(ICCameraFile *f in [a subarrayWithRange:NSMakeRange(0,MIN(10,a.count))])NSLog(@"%@ %lld %x",f.name,f.fileSize,f.ptpObjectHandle);
 uint32_t cmd[]={12,0x10010001,0};
 [d requestSendPTPCommand:[NSData dataWithBytes:cmd length:12] outData:nil completion:^(NSData *data,NSData *resp,NSError *e){
 NSLog(@"info %@ %@ %@",[data subdataWithRange:NSMakeRange(0,MIN(data.length,200))],resp,e);
 [d requestCloseSession];}];
}
@end
int main(){@autoreleasepool{
 ICDeviceBrowser *b=[ICDeviceBrowser new]; Probe *p=[Probe new];b.delegate=p;[b start];
 [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:900]];[b stop];NSLog(@"%@",p);
}}
