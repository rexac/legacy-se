#import <UIKit/UIKit.h>

void LCPresentDocumentImport(UIViewController<UIDocumentPickerDelegate> *presenter,
                             void (^didSelect)(NSURL *file));
