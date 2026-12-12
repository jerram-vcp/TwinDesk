#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import "Wire.h"

NSString *TDNewCode(void);
NSString *TDNormalize(NSString *code);
nw_parameters_t TDParameters(NSString *code);
void TDSend(nw_connection_t c, NSData *data);
void TDSendFrame(nw_connection_t c, NSData *data, BOOL key);
void TDByte(nw_connection_t c, uint8_t value);
// All callbacks run on the connection queue (main). nil means failure.
void TDRead(nw_connection_t c, uint32_t length, void (^done)(NSData *));
