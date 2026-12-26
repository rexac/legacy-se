#ifndef LCLayout_h
#define LCLayout_h
#include <math.h>
typedef struct {double bottom, composerY, composerHeight, timelineY, timelineHeight;} LCLayout;
/* keyboardTop is converted by UIKit into the root view's coordinate space. */
static inline LCLayout LCComputeLayout(double height,double top,double bottomInset,double keyboardTop,int chat,int goal) {
 double bottom=fmax(top,fmin(height-bottomInset,keyboardTop));
 double reserved=chat?96:0;
 double timelineTop=top+56+32+(chat&&goal?32:0);
 LCLayout r={bottom,bottom-reserved,chat?88:0,timelineTop,fmax(0,bottom-timelineTop-reserved)};
 return r;
}
#endif
