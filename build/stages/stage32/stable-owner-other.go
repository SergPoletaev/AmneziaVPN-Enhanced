//go:build !windows

package fakedns

import "os"

// Preserve the experimental sentinel semantics outside Windows.
func acquireStableOwner(dir string)(*os.File,error){return nil,nil}
