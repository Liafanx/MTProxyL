//go:build !unix

package logs

import "os/exec"

func configureProcessGroup(cmd *exec.Cmd) {}
