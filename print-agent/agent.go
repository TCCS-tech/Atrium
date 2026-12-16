package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"runtime"
	"strings"
	"sync/atomic"
	"time"
)

const agentVersion = "1.0.0"

type Config struct {
	ServerURL    string        `json:"server_url"`
	Location     string        `json:"location"`
	PrinterName  string        `json:"printer_name"`
	Token        string        `json:"token"`
	SumatraPath  string        `json:"sumatra_path"`
	Media        string        `json:"media"`
	PollInterval time.Duration `json:"-"`
	FallbackPoll time.Duration `json:"-"`
	DryRun       bool          `json:"dry_run"`
}

type PrintJobPayload struct {
	ID        int64  `json:"id"`
	Location  string `json:"location"`
	Title     string `json:"title"`
	PDFBase64 string `json:"pdf_base64"`
}

type Printer interface {
	Print(ctx context.Context, pdfPath string) error
}

type Agent struct {
	cfg          Config
	printer      Printer
	hostname     string
	apiClient    *http.Client
	sseClient    *http.Client
	sseConnected atomic.Bool
	triggerCh    chan struct{}
	logger       *log.Logger
}

func NewAgent(cfg Config, printer Printer, logger *log.Logger) *Agent {
	if cfg.PollInterval <= 0 {
		cfg.PollInterval = 30 * time.Second
	}
	if cfg.FallbackPoll <= 0 {
		cfg.FallbackPoll = 3 * time.Second
	}
	cfg.ServerURL = strings.TrimRight(strings.TrimSpace(cfg.ServerURL), "/")
	cfg.Location = strings.ToLower(strings.TrimSpace(cfg.Location))

	hostname, _ := os.Hostname()
	if logger == nil {
		logger = log.Default()
	}

	transport := &http.Transport{
		DialContext: (&net.Dialer{
			Timeout:   10 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		TLSHandshakeTimeout: 10 * time.Second,
	}

	return &Agent{
		cfg:       cfg,
		printer:   printer,
		hostname:  hostname,
		apiClient: &http.Client{Timeout: 20 * time.Second, Transport: transport},
		sseClient: &http.Client{Timeout: 0, Transport: transport},
		triggerCh: make(chan struct{}, 1),
		logger:    logger,
	}
}

func (a *Agent) Run(ctx context.Context) {
	a.logger.Printf("Atrium print agent v%s starting (server=%s location=%s printer=%q dry_run=%v)",
		agentVersion, a.cfg.ServerURL, a.cfg.Location, a.cfg.PrinterName, a.cfg.DryRun)

	// Drain any pending jobs immediately on startup.
	a.triggerDrain()

	go a.sseLoop(ctx)
	go a.pollLoop(ctx)

	for {
		select {
		case <-ctx.Done():
			a.logger.Printf("Atrium print agent stopping")
			return
		case <-a.triggerCh:
			a.drainQueue(ctx)
		}
	}
}

func (a *Agent) triggerDrain() {
	select {
	case a.triggerCh <- struct{}{}:
	default:
	}
}

func (a *Agent) sseLoop(ctx context.Context) {
	backoff := time.Second
	maxBackoff := 30 * time.Second

	for {
		if ctx.Err() != nil {
			return
		}

		connected, err := a.connectSSE(ctx)
		a.sseConnected.Store(false)

		if ctx.Err() != nil {
			return
		}
		if connected {
			backoff = time.Second
		}
		if err != nil {
			a.logger.Printf("SSE disconnected (%v); reconnecting in %s (polling failsafe active)", err, backoff)
		}

		select {
		case <-ctx.Done():
			return
		case <-time.After(backoff):
		}

		backoff *= 2
		if backoff > maxBackoff {
			backoff = maxBackoff
		}
	}
}

func (a *Agent) connectSSE(ctx context.Context) (bool, error) {
	q := url.Values{}
	q.Set("location", a.cfg.Location)
	q.Set("hostname", a.hostname)
	q.Set("printer_name", a.cfg.PrinterName)
	q.Set("platform", runtime.GOOS+"/"+runtime.GOARCH)
	q.Set("version", agentVersion)

	endpoint := fmt.Sprintf("%s/api/print_jobs/stream?%s", a.cfg.ServerURL, q.Encode())
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return false, err
	}
	req.Header.Set("Accept", "text/event-stream")
	a.applyAuth(req)

	resp, err := a.sseClient.Do(req)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return false, fmt.Errorf("HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	a.sseConnected.Store(true)
	a.logger.Printf("SSE connected to %s (location=%s)", a.cfg.ServerURL, a.cfg.Location)
	// Drain any jobs queued while we were reconnecting.
	a.triggerDrain()

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 0, 16*1024), 256*1024)

	var currentEvent string
	for scanner.Scan() {
		line := scanner.Text()
		if strings.HasPrefix(line, "event:") {
			currentEvent = strings.TrimSpace(strings.TrimPrefix(line, "event:"))
		} else if line == "" {
			if currentEvent == "print_job" {
				a.triggerDrain()
			}
			currentEvent = ""
		}
	}

	if err := scanner.Err(); err != nil {
		return true, err
	}
	return true, io.EOF
}

func (a *Agent) pollLoop(ctx context.Context) {
	ticker := time.NewTicker(a.cfg.FallbackPoll)
	defer ticker.Stop()

	lastPoll := time.Now()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			if a.sseConnected.Load() {
				if now.Sub(lastPoll) < a.cfg.PollInterval {
					continue
				}
			}
			lastPoll = now
			a.triggerDrain()
		}
	}
}

func (a *Agent) drainQueue(ctx context.Context) {
	for ctx.Err() == nil {
		job, err := a.claimNext(ctx)
		if err != nil {
			a.logger.Printf("Claim error: %v", err)
			return
		}
		if job == nil {
			return
		}

		a.processJob(ctx, job)
	}
}

func (a *Agent) claimNext(ctx context.Context) (*PrintJobPayload, error) {
	body := map[string]string{
		"location":     a.cfg.Location,
		"hostname":     a.hostname,
		"printer_name": a.cfg.PrinterName,
		"platform":     runtime.GOOS + "/" + runtime.GOARCH,
		"version":      agentVersion,
	}
	raw, _ := json.Marshal(body)

	endpoint := fmt.Sprintf("%s/api/print_jobs/claim", a.cfg.ServerURL)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	a.applyAuth(req)

	resp, err := a.apiClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusNoContent {
		return nil, nil
	}
	if resp.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return nil, fmt.Errorf("HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(msg)))
	}

	var job PrintJobPayload
	if err := json.NewDecoder(resp.Body).Decode(&job); err != nil {
		return nil, err
	}
	return &job, nil
}

func (a *Agent) processJob(ctx context.Context, job *PrintJobPayload) {
	a.logger.Printf("Processing print job #%d (%s)", job.ID, job.Title)

	pdfBytes, err := base64.StdEncoding.DecodeString(job.PDFBase64)
	if err != nil {
		a.logger.Printf("Job #%d base64 decode failed: %v", job.ID, err)
		a.reportComplete(ctx, job.ID, "failed", fmt.Sprintf("decode PDF: %v", err))
		return
	}

	tmpFile, err := os.CreateTemp("", fmt.Sprintf("atrium-badge-%d-*.pdf", job.ID))
	if err != nil {
		a.logger.Printf("Job #%d temp file failed: %v", job.ID, err)
		a.reportComplete(ctx, job.ID, "failed", fmt.Sprintf("create temp file: %v", err))
		return
	}
	pdfPath := tmpFile.Name()
	if !a.cfg.DryRun {
		defer os.Remove(pdfPath)
	}

	if _, err := tmpFile.Write(pdfBytes); err != nil {
		tmpFile.Close()
		a.logger.Printf("Job #%d write failed: %v", job.ID, err)
		a.reportComplete(ctx, job.ID, "failed", fmt.Sprintf("write PDF: %v", err))
		return
	}
	tmpFile.Close()

	if a.cfg.DryRun {
		a.logger.Printf("DRY RUN: saved job #%d PDF to %s (%d bytes)", job.ID, pdfPath, len(pdfBytes))
		a.reportComplete(ctx, job.ID, "printed", "")
		return
	}

	if err := a.printer.Print(ctx, pdfPath); err != nil {
		a.logger.Printf("Job #%d print failed: %v", job.ID, err)
		a.reportComplete(ctx, job.ID, "failed", err.Error())
		return
	}

	a.logger.Printf("Job #%d printed successfully", job.ID)
	a.reportComplete(ctx, job.ID, "printed", "")
}

func (a *Agent) reportComplete(ctx context.Context, jobID int64, status string, errMsg string) {
	payload := map[string]string{"status": status}
	if errMsg != "" {
		payload["error"] = errMsg
	}
	raw, _ := json.Marshal(payload)

	endpoint := fmt.Sprintf("%s/api/print_jobs/%d/complete", a.cfg.ServerURL, jobID)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(raw))
	if err != nil {
		a.logger.Printf("Job #%d complete request build error: %v", jobID, err)
		return
	}
	req.Header.Set("Content-Type", "application/json")
	a.applyAuth(req)

	resp, err := a.apiClient.Do(req)
	if err != nil {
		a.logger.Printf("Job #%d complete report error: %v", jobID, err)
		return
	}
	resp.Body.Close()
}

func (a *Agent) applyAuth(req *http.Request) {
	if a.cfg.Token != "" {
		req.Header.Set("Authorization", "Bearer "+a.cfg.Token)
	}
}
