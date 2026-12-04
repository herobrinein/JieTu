package main

import (
	"fmt"
	"path/filepath"
	"syscall"
	"unsafe"
)

var (
	shellExecute = systemDLL("shell32.dll").NewProc("ShellExecuteW")
	messageBox   = systemDLL("user32.dll").NewProc("MessageBoxW")
)

func systemDLL(name string) *syscall.LazyDLL {
	// Resolve the system directory with Windows to avoid the executable's directory.
	buffer := make([]uint16, syscall.MAX_PATH)
	getSystemDirectory := syscall.NewLazyDLL("kernel32.dll").NewProc("GetSystemDirectoryW")
	count, _, _ := getSystemDirectory.Call(uintptr(unsafe.Pointer(&buffer[0])), uintptr(len(buffer)))
	if count > 0 && count < uintptr(len(buffer)) {
		name = filepath.Join(syscall.UTF16ToString(buffer[:count]), name)
	}
	return syscall.NewLazyDLL(name)
}

func openBrowser(address string) error {
	verb, _ := syscall.UTF16PtrFromString("open")
	url, err := syscall.UTF16PtrFromString(address)
	if err != nil {
		return err
	}
	result, _, _ := shellExecute.Call(0, uintptr(unsafe.Pointer(verb)), uintptr(unsafe.Pointer(url)), 0, 0, 1)
	if result <= 32 {
		return fmt.Errorf("Windows 错误代码 %d", result)
	}
	return nil
}

func showError(message string) {
	title, _ := syscall.UTF16PtrFromString("界图网页版")
	body, _ := syscall.UTF16PtrFromString(message)
	messageBox.Call(0, uintptr(unsafe.Pointer(body)), uintptr(unsafe.Pointer(title)), 0x10)
}
