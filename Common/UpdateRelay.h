#import <Foundation/Foundation.h>
#import <Network/Network.h>

// A separate connection authenticated by the normal TwinDesk pairing code.
enum { TDUpdateOffer = 0xD3 };
// The caller has already consumed TDUpdateOffer. Only these fixed names are sent.
void TDSendReceiverUpdate(nw_connection_t link, NSDictionary<NSString *, NSData *> *files);
// Requires the authenticated Host address. Completion occurs once on
// main, asynchronously, with nil for any failure or no cached update. Cancelling
// the returned connection also completes with nil. No files are written.
nw_connection_t TDReceiveUpdate(NSString *address, NSString *code,
    void (^done)(NSDictionary<NSString *, NSData *> *files));
