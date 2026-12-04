package main

import "os/exec"

func openBrowser(address string) error {
	return exec.Command("/usr/bin/open", address).Run()
}

func showError(message string) {
	_ = exec.Command("/usr/bin/logger", "-t", "JieTuWeb", message).Run()
}
