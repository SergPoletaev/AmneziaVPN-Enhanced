//go:build windows

package fakedns

import (
 "fmt"
 "os"
 "path/filepath"

 "golang.org/x/sys/windows"
)

// Keep the permanent file open with zero sharing. Unlike a PID or sentinel,
// this proves that no current v2 process owns the journal. Windows releases
// the handle on abrupt termination. Reject reparse points/hardlinks.
func acquireStableOwner(dir string)(*os.File,error){
 path:=filepath.Join(dir,"mapping.owner")
 name,e:=windows.UTF16PtrFromString(path);if e!=nil{return nil,e}
 h,e:=windows.CreateFile(name,windows.GENERIC_READ|windows.GENERIC_WRITE,0,nil,windows.OPEN_ALWAYS,windows.FILE_ATTRIBUTE_NORMAL|windows.FILE_FLAG_OPEN_REPARSE_POINT,0)
 if e!=nil{return nil,fmt.Errorf("stable DNS OS ownership unavailable: %w",e)}
 var info windows.ByHandleFileInformation
 if e=windows.GetFileInformationByHandle(h,&info);e!=nil||info.FileAttributes&(windows.FILE_ATTRIBUTE_DIRECTORY|windows.FILE_ATTRIBUTE_REPARSE_POINT)!=0||info.NumberOfLinks!=1{
  _=windows.CloseHandle(h);return nil,fmt.Errorf("invalid stable DNS owner object")
 }
 return os.NewFile(uintptr(h),path),nil
}
