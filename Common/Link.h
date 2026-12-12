#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import "Wire.h"

NSString *TDNewCode(void); // random 256-bit TLS secret, never the visible code
NSString *TDSixDigits(void);
NSString *TDDigits(NSString *input);
NSString *TDNormalize(NSString *code);
nw_parameters_t TDParameters(NSString *code);
void TDSend(nw_connection_t c, NSData *data);
void TDSendFrame(nw_connection_t c, NSData *data, BOOL key);
void TDByte(nw_connection_t c, uint8_t value);
// All callbacks run on the connection queue (main). nil means failure.
void TDRead(nw_connection_t c, uint32_t length, void (^done)(NSData *));
