// Package panel provides panel process control.
package panel

import (
	"os"
	"runtime"
	"syscall"
	"time"

	"github.com/mhsanaei/x-l/v3/internal/logger"
	"github.com/mhsanaei/x-l/v3/internal/web/global"
)

// PanelService provides panel process control.
type PanelService struct{}

func (s *PanelService) RestartPanel(delay time.Duration) error {
	go func() {
		time.Sleep(delay)
		if global.TriggerRestart() {
			return
		}
		if runtime.GOOS == "windows" {
			logger.Error("panel restart: no restart hook registered (SIGHUP unsupported on Windows)")
			return
		}
		p, err := os.FindProcess(syscall.Getpid())
		if err != nil {
			logger.Error("panel restart: FindProcess failed:", err)
			return
		}
		if err := p.Signal(syscall.SIGHUP); err != nil {
			logger.Error("failed to send SIGHUP signal:", err)
		}
	}()
	return nil
}
