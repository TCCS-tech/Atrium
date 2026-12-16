//go:build !darwin && !windows

package main

import (
	"context"
	"fmt"
	"os/exec"
	"strings"
)

type OSPrinter struct {
	printerName string
	media       string
}

func NewOSPrinter(cfg Config) Printer {
	return &OSPrinter{
		printerName: strings.TrimSpace(cfg.PrinterName),
		media:       strings.TrimSpace(cfg.Media),
	}
}

func (p *OSPrinter) Print(ctx context.Context, pdfPath string) error {
	args := []string{}
	if p.printerName != "" {
		args = append(args, "-d", p.printerName)
	}
	if p.media != "" {
		args = append(args, "-o", "media="+p.media)
	}
	args = append(args, pdfPath)

	cmd := exec.CommandContext(ctx, "lp", args...)
	output, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("lp failed: %w (%s)", err, strings.TrimSpace(string(output)))
	}
	return nil
}
