#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <CoreFoundation/CoreFoundation.h>
int main(int argc,char**argv){
 if(argc<4){fprintf(stderr,"usage: overlay.plist domain1 domain2 ...\n");return 1;}
 int fd=open(argv[1],O_RDONLY); if(fd<0){perror("open");return 2;}
 struct stat st; fstat(fd,&st);
 unsigned char *buf=malloc(st.st_size); ssize_t n=read(fd,buf,st.st_size); close(fd);
 if(n!=st.st_size){fprintf(stderr,"read failed\n");return 2;}
 CFDataRef data=CFDataCreate(NULL,buf,n); free(buf);
 CFPropertyListRef pl=CFPropertyListCreateWithData(NULL,data,0,NULL,NULL); CFRelease(data);
 if(!pl || CFGetTypeID(pl)!=CFDictionaryGetTypeID()){fprintf(stderr,"not dict plist\n");return 3;}
 CFDictionaryRef dict=(CFDictionaryRef)pl; CFIndex nkeys=CFDictionaryGetCount(dict);
 CFStringRef *keys=malloc(sizeof(CFStringRef)*nkeys); CFTypeRef *vals=malloc(sizeof(CFTypeRef)*nkeys);
 CFDictionaryGetKeysAndValues(dict,(const void**)keys,(const void**)vals);
 setgid(501); setuid(501); setenv("HOME","/var/mobile",1);
 for(int a=2;a<argc;a++){
  CFStringRef dom=CFStringCreateWithCString(NULL,argv[a],kCFStringEncodingUTF8);
  CFArrayRef old=CFPreferencesCopyKeyList(dom,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
  if(old){ CFIndex no=CFArrayGetCount(old); for(CFIndex i=0;i<no;i++){ CFStringRef k=CFArrayGetValueAtIndex(old,i); CFPreferencesSetValue(k,NULL,dom,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);} CFRelease(old); }
  for(CFIndex i=0;i<nkeys;i++) CFPreferencesSetValue(keys[i],vals[i],dom,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
  Boolean ok=CFPreferencesSynchronize(dom,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
  printf("%s: keys=%ld sync=%d\n",argv[a],(long)nkeys,ok);
  CFRelease(dom);
 }
 return 0;
}
