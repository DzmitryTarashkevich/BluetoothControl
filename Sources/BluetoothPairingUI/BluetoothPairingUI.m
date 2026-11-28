#import "BluetoothPairingUI.h"

IOBluetoothPairingController *CreateBluetoothPairingPanel(void) {
    // Swift imports the factory as init(), which uses -init and does not load the panel.
    return [IOBluetoothPairingController pairingController];
}
