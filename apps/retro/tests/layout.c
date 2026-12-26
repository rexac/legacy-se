#include "LCLayout.h"
#include <assert.h>
#include <float.h>
#include <stdio.h>
static void near(double a,double b){assert(fabs(a-b)<.0001);}
int main(void){
 LCLayout resting=LCComputeLayout(568,20,0,DBL_MAX,1,1);
 near(resting.composerY,472);near(resting.composerY+resting.composerHeight,560);
 /* Repeat keyboard transitions: layout must derive from absolute UIKit coordinates. */
 for(int i=0;i<100;i++){
  LCLayout sogou=LCComputeLayout(568,20,0,286,1,1);
  near(sogou.bottom,286);near(sogou.composerY,190);near(sogou.composerY+sogou.composerHeight,278);
  LCLayout hidden=LCComputeLayout(568,20,0,DBL_MAX,1,1);
  near(hidden.composerY,resting.composerY);near(hidden.timelineHeight,resting.timelineHeight);
 }
 /* Other keyboard heights, landscape, and modern bottom insets. */
 const double heights[]={568,667,320,1024};const double keyboards[]={244,320,180,600};
 for(int i=0;i<4;i++){LCLayout r=LCComputeLayout(heights[i],20,0,keyboards[i],1,0);assert(r.timelineHeight>=0);assert(r.composerY>=20);assert(r.composerY+r.composerHeight<=keyboards[i]);}
 LCLayout safe=LCComputeLayout(844,44,34,DBL_MAX,1,0);near(safe.bottom,810);
 LCLayout list=LCComputeLayout(568,20,0,DBL_MAX,0,0);near(list.composerHeight,0);near(list.timelineHeight,460);
 puts("PASS: absolute keyboard geometry, 100 show/hide cycles, multiple sizes and safe insets");
}
