//go:build windows

package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

type OSPrinter struct {
	printerName string
	sumatraPath string
}

func NewOSPrinter(cfg Config) Printer {
	return &OSPrinter{
		printerName: strings.TrimSpace(cfg.PrinterName),
		sumatraPath: strings.TrimSpace(cfg.SumatraPath),
	}
}

func (p *OSPrinter) Print(ctx context.Context, pdfPath string) error {
	sumatra, err := p.resolveSumatraPath()
	if err != nil {
		return err
	}

	args := []string{"-silent", "-print-settings", "noscale,landscape"}
	if p.printerName != "" {
		args = append(args, "-print-to", p.printerName)
	} else {
		args = append(args, "-print-to-default")
	}
	args = append(args, pdfPath)

	cmd := exec.CommandContext(ctx, sumatra, args...)
	output, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("SumatraPDF failed: %w (%s)", err, strings.TrimSpace(string(output)))
	}
	return nil
}

func (p *OSPrinter) resolveSumatraPath() (string, error) {
	if p.sumatraPath != "" {
		if _, err := os.Stat(p.sumatraPath); err == nil {
			return p.sumatraPath, nil
		}
		return "", fmt.Errorf("SumatraPDF not found at %s", p.sumatraPath)
	}

	// 1. Check alongside this executable
	if exePath, err := os.Executable(); err == nil {
		candidate := filepath.Join(filepath.Dir(exePath), "SumatraPDF.exe")
		if _, err := os.Stat(candidate); err == nil {
			return candidate, nil
		}
	}

	// 2. Check PATH
	if found, err := exec.LookPath("SumatraPDF.exe"); err == nil {
		return found, nil
	}

	// 3. Check standard Windows install locations
	candidates := []string{
		filepath.Join(os.Getenv("LOCALAPPDATA"), "SumatraPDF", "SumatraPDF.exe"),
		filepath.Join(os.Getenv("ProgramFiles"), "SumatraPDF", "SumatraPDF.exe"),
		filepath.Join(os.Getenv("ProgramFiles(x86)"), "SumatraPDF", "SumatraPDF.exe"),
	}
	for _, c := range candidates {
		if c != "" {
			if _, err := os.Stat(c); err == nil {
				return c, nil
			}
		}
	}

	return "", fmt.Errorf("SumatraPDF.exe not found; place portable SumatraPDF.exe next to atrium-print-agent.exe or set --sumatra")
}
