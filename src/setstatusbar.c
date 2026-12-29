#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <CoreFoundation/CoreFoundation.h>
int main(int argc,char**argv){
 if(argc<3){fprintf(stderr,"usage: carrier_name statusbar_name\n");return 1;}
 setgid(501); setuid(501); setenv("HOME","/var/mobile",1); setbuf(stdout,NULL);
 CFStringRef carrier=CFStringCreateWithCString(NULL,argv[1],kCFStringEncodingUTF8);
 CFStringRef display=CFStringCreateWithCString(NULL,argv[2],kCFStringEncodingUTF8);
 CFMutableDictionaryRef d=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
 CFDictionarySetValue(d,CFSTR("AllowPrefixMatching"),kCFBooleanFalse);
 CFDictionarySetValue(d,CFSTR("CarrierName"),carrier);
 CFDictionarySetValue(d,CFSTR("StatusBarCarrierName"),display);
 CFMutableArrayRef arr=CFArrayCreateMutable(NULL,0,&kCFTypeArrayCallBacks);
 CFArrayAppendValue(arr,d);
 CFStringRef app=CFSTR("com.apple.carrier");
 CFPreferencesSetValue(CFSTR("StatusBarImages"),arr,app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
 Boolean ok=CFPreferencesSynchronize(app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
 printf("sync=%d\n",ok);
 return 0; }
