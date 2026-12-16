package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/kardianos/service"
)

type program struct {
	cfg    Config
	logger *log.Logger
	mu     sync.Mutex
	cancel context.CancelFunc
	done   chan struct{}
}

func (p *program) Start(s service.Service) error {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})

	p.mu.Lock()
	p.cancel = cancel
	p.done = done
	p.mu.Unlock()

	agent := NewAgent(p.cfg, NewOSPrinter(p.cfg), p.logger)
	go func() {
		defer close(done)
		agent.Run(ctx)
	}()
	return nil
}

func (p *program) Stop(s service.Service) error {
	p.mu.Lock()
	cancel := p.cancel
	done := p.done
	p.mu.Unlock()

	if cancel != nil {
		cancel()
	}
	if done != nil {
		select {
		case <-done:
		case <-time.After(5 * time.Second):
		}
	}
	return nil
}

func main() {
	var (
		serviceAction string
		configPath    string
		serverURL     string
		location      string
		printerName   string
		token         string
		sumatraPath   string
		media         string
		pollInterval  time.Duration
		fallbackPoll  time.Duration
		dryRun        bool
	)

	flag.StringVar(&serviceAction, "service", "", "Service control action: install, uninstall, start, stop, restart, status")
	flag.StringVar(&configPath, "config", "", "Path to config.json (defaults to config.json next to binary if present)")
	flag.StringVar(&serverURL, "server", "", "Atrium server base URL (e.g. https://atrium.tccs.org)")
	flag.StringVar(&location, "location", "", "Campus location (elementary, secondary, gate)")
	flag.StringVar(&printerName, "printer", "", "OS printer queue name (e.g. Brother QL-820NWB)")
	flag.StringVar(&token, "token", "", "Optional PRINT_AGENT_TOKEN bearer secret")
	flag.StringVar(&sumatraPath, "sumatra", "", "Windows only: path to SumatraPDF.exe")
	flag.StringVar(&media, "media", "", "macOS/Linux only: optional CUPS media option (e.g. Custom.60x86mm)")
	flag.DurationVar(&pollInterval, "poll-interval", 30*time.Second, "Failsafe poll interval while SSE is connected")
	flag.DurationVar(&fallbackPoll, "fallback-poll", 3*time.Second, "Poll interval while SSE is disconnected")
	flag.BoolVar(&dryRun, "dry-run", false, "Save claimed PDFs to temp directory instead of sending to printer")
	flag.Parse()

	// Allow positional service command as a shorthand (e.g. `atrium-print-agent.exe install`)
	if serviceAction == "" && flag.NArg() > 0 {
		switch strings.ToLower(flag.Arg(0)) {
		case "install", "uninstall", "start", "stop", "restart", "status":
			serviceAction = strings.ToLower(flag.Arg(0))
		}
	}

	cfg := loadConfig(configPath, Config{
		ServerURL:    firstNonEmpty(serverURL, os.Getenv("ATRIUM_SERVER_URL")),
		Location:     firstNonEmpty(location, os.Getenv("ATRIUM_LOCATION")),
		PrinterName:  firstNonEmpty(printerName, os.Getenv("ATRIUM_PRINTER_NAME")),
		Token:        firstNonEmpty(token, os.Getenv("ATRIUM_PRINT_TOKEN")),
		SumatraPath:  firstNonEmpty(sumatraPath, os.Getenv("ATRIUM_SUMATRA_PATH")),
		Media:        firstNonEmpty(media, os.Getenv("ATRIUM_MEDIA")),
		PollInterval: pollInterval,
		FallbackPoll: fallbackPoll,
		DryRun:       dryRun,
	})

	svcArgs := buildServiceArgs(configPath, cfg)
	svcConfig := &service.Config{
		Name:        "AtriumPrintAgent",
		DisplayName: "Atrium Visitor Badge Print Agent",
		Description: "Streams visitor badge print jobs from TCCS Atrium and prints to the local Brother QL-820 printer.",
		Arguments:   svcArgs,
	}

	prg := &program{
		cfg:    cfg,
		logger: log.New(os.Stdout, "[atrium-print-agent] ", log.LstdFlags),
	}

	svc, err := service.New(prg, svcConfig)
	if err != nil {
		log.Fatalf("Failed to initialize service: %v", err)
	}

	if serviceAction != "" {
		if err := handleServiceAction(svc, serviceAction, cfg); err != nil {
			log.Fatalf("Service %s failed: %v", serviceAction, err)
		}
		return
	}

	if err := validateConfig(cfg); err != nil {
		fmt.Fprintf(os.Stderr, "Configuration error: %v\n\n", err)
		flag.Usage()
		os.Exit(2)
	}

	if err := svc.Run(); err != nil {
		log.Fatalf("Agent exited with error: %v", err)
	}
}

func handleServiceAction(svc service.Service, action string, cfg Config) error {
	switch action {
	case "install":
		if err := validateConfig(cfg); err != nil {
			return fmt.Errorf("cannot install service without valid config: %w", err)
		}
		if err := svc.Install(); err != nil {
			return err
		}
		fmt.Printf("Installed service %q for location %q (%s)\n", "AtriumPrintAgent", cfg.Location, cfg.ServerURL)
		return nil
	case "status":
		status, err := svc.Status()
		if err != nil {
			return err
		}
		switch status {
		case service.StatusRunning:
			fmt.Println("AtriumPrintAgent: running")
		case service.StatusStopped:
			fmt.Println("AtriumPrintAgent: stopped")
		default:
			fmt.Println("AtriumPrintAgent: unknown")
		}
		return nil
	default:
		if err := service.Control(svc, action); err != nil {
			return err
		}
		fmt.Printf("Service %s succeeded.\n", action)
		return nil
	}
}

func loadConfig(explicitPath string, overrides Config) Config {
	var fileCfg Config

	path := explicitPath
	if path == "" {
		if exePath, err := os.Executable(); err == nil {
			candidate := filepath.Join(filepath.Dir(exePath), "config.json")
			if _, err := os.Stat(candidate); err == nil {
				path = candidate
			}
		}
	}

	if path != "" {
		if data, err := os.ReadFile(path); err == nil {
			if err := json.Unmarshal(data, &fileCfg); err != nil {
				log.Printf("Warning: could not parse %s: %v", path, err)
			}
		} else if explicitPath != "" {
			log.Fatalf("Could not read config file %s: %v", explicitPath, err)
		}
	}

	merged := Config{
		ServerURL:    firstNonEmpty(overrides.ServerURL, fileCfg.ServerURL),
		Location:     strings.ToLower(strings.TrimSpace(firstNonEmpty(overrides.Location, fileCfg.Location))),
		PrinterName:  firstNonEmpty(overrides.PrinterName, fileCfg.PrinterName),
		Token:        firstNonEmpty(overrides.Token, fileCfg.Token),
		SumatraPath:  firstNonEmpty(overrides.SumatraPath, fileCfg.SumatraPath),
		Media:        firstNonEmpty(overrides.Media, fileCfg.Media),
		PollInterval: overrides.PollInterval,
		FallbackPoll: overrides.FallbackPoll,
		DryRun:       overrides.DryRun || fileCfg.DryRun,
	}
	return merged
}

func buildServiceArgs(configPath string, cfg Config) []string {
	if configPath != "" {
		absPath, err := filepath.Abs(configPath)
		if err == nil {
			return []string{"--config", absPath}
		}
		return []string{"--config", configPath}
	}

	args := []string{}
	if cfg.ServerURL != "" {
		args = append(args, "--server", cfg.ServerURL)
	}
	if cfg.Location != "" {
		args = append(args, "--location", cfg.Location)
	}
	if cfg.PrinterName != "" {
		args = append(args, "--printer", cfg.PrinterName)
	}
	if cfg.Token != "" {
		args = append(args, "--token", cfg.Token)
	}
	if cfg.SumatraPath != "" {
		args = append(args, "--sumatra", cfg.SumatraPath)
	}
	if cfg.Media != "" {
		args = append(args, "--media", cfg.Media)
	}
	return args
}

func validateConfig(cfg Config) error {
	if strings.TrimSpace(cfg.ServerURL) == "" {
		return fmt.Errorf("--server (or ATRIUM_SERVER_URL / config.json server_url) is required")
	}
	switch cfg.Location {
	case "elementary", "secondary", "gate":
		return nil
	default:
		return fmt.Errorf("--location must be one of: elementary, secondary, gate (got %q)", cfg.Location)
	}
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}
