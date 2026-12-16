package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"sync"
	"testing"
	"time"
)

type fakePrinter struct {
	mu      sync.Mutex
	printed [][]byte
	err     error
}

func (f *fakePrinter) Print(ctx context.Context, pdfPath string) error {
	data, err := os.ReadFile(pdfPath)
	if err != nil {
		return err
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.err != nil {
		return f.err
	}
	f.printed = append(f.printed, data)
	return nil
}

func (f *fakePrinter) Count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.printed)
}

func TestAgentSSETriggersImmediatePrint(t *testing.T) {
	pdfSample := []byte("%PDF-1.4 fake badge content")
	sseNotify := make(chan struct{}, 1)
	completedCh := make(chan map[string]string, 1)

	var mu sync.Mutex
	jobPending := false

	mux := http.NewServeMux()
	mux.HandleFunc("/api/print_jobs/stream", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("location") != "elementary" {
			http.Error(w, "bad location", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		flusher := w.(http.Flusher)
		fmt.Fprint(w, "event: connected\ndata: {\"location\":\"elementary\"}\n\n")
		flusher.Flush()

		select {
		case <-sseNotify:
			fmt.Fprint(w, "event: print_job\ndata: {\"job_id\":101,\"location\":\"elementary\"}\n\n")
			flusher.Flush()
		case <-r.Context().Done():
			return
		}
		<-r.Context().Done()
	})

	mux.HandleFunc("/api/print_jobs/claim", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if !jobPending {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		jobPending = false
		_ = json.NewEncoder(w).Encode(PrintJobPayload{
			ID:        101,
			Location:  "elementary",
			Title:     "Test Visitor",
			PDFBase64: base64.StdEncoding.EncodeToString(pdfSample),
		})
	})

	mux.HandleFunc("/api/print_jobs/101/complete", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		completedCh <- body
		w.WriteHeader(http.StatusOK)
	})

	server := httptest.NewServer(mux)
	defer server.Close()

	printer := &fakePrinter{}
	agent := NewAgent(Config{
		ServerURL:    server.URL,
		Location:     "elementary",
		PrinterName:  "Brother QL-820NWB",
		PollInterval: 10 * time.Second,
		FallbackPoll: 10 * time.Second,
	}, printer, log.New(io.Discard, "", 0))

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go agent.Run(ctx)

	// Wait briefly for SSE to connect, then trigger a job via SSE only.
	time.Sleep(150 * time.Millisecond)
	mu.Lock()
	jobPending = true
	mu.Unlock()
	sseNotify <- struct{}{}

	select {
	case result := <-completedCh:
		if result["status"] != "printed" {
			t.Fatalf("expected status=printed, got %v", result)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for SSE-triggered print completion")
	}

	if printer.Count() != 1 {
		t.Fatalf("expected 1 printed PDF, got %d", printer.Count())
	}
}

func TestAgentPollingFailsafeWhenSSEDown(t *testing.T) {
	pdfSample := []byte("%PDF-1.4 fallback badge")
	completedCh := make(chan map[string]string, 1)

	var mu sync.Mutex
	jobPending := true

	mux := http.NewServeMux()
	mux.HandleFunc("/api/print_jobs/stream", func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "SSE unavailable", http.StatusServiceUnavailable)
	})
	mux.HandleFunc("/api/print_jobs/claim", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if !jobPending {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		jobPending = false
		_ = json.NewEncoder(w).Encode(PrintJobPayload{
			ID:        202,
			Location:  "gate",
			Title:     "Fallback Visitor",
			PDFBase64: base64.StdEncoding.EncodeToString(pdfSample),
		})
	})
	mux.HandleFunc("/api/print_jobs/202/complete", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		completedCh <- body
		w.WriteHeader(http.StatusOK)
	})

	server := httptest.NewServer(mux)
	defer server.Close()

	printer := &fakePrinter{}
	agent := NewAgent(Config{
		ServerURL:    server.URL,
		Location:     "gate",
		PollInterval: 5 * time.Second,
		FallbackPoll: 100 * time.Millisecond,
	}, printer, log.New(io.Discard, "", 0))

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go agent.Run(ctx)

	select {
	case result := <-completedCh:
		if result["status"] != "printed" {
			t.Fatalf("expected status=printed, got %v", result)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for fallback polling print completion")
	}
}

func TestAgentReportsFailureOnPrinterError(t *testing.T) {
	pdfSample := []byte("%PDF-1.4 broken printer")
	completedCh := make(chan map[string]string, 1)

	var mu sync.Mutex
	jobPending := true

	mux := http.NewServeMux()
	mux.HandleFunc("/api/print_jobs/stream", func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "unavailable", http.StatusServiceUnavailable)
	})
	mux.HandleFunc("/api/print_jobs/claim", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		if !jobPending {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		jobPending = false
		_ = json.NewEncoder(w).Encode(PrintJobPayload{
			ID:        303,
			Location:  "secondary",
			Title:     "Error Test",
			PDFBase64: base64.StdEncoding.EncodeToString(pdfSample),
		})
	})
	mux.HandleFunc("/api/print_jobs/303/complete", func(w http.ResponseWriter, r *http.Request) {
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		completedCh <- body
		w.WriteHeader(http.StatusOK)
	})

	server := httptest.NewServer(mux)
	defer server.Close()

	printer := &fakePrinter{err: errors.New("out of labels")}
	agent := NewAgent(Config{
		ServerURL:    server.URL,
		Location:     "secondary",
		FallbackPoll: 100 * time.Millisecond,
	}, printer, log.New(io.Discard, "", 0))

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go agent.Run(ctx)

	select {
	case result := <-completedCh:
		if result["status"] != "failed" || result["error"] != "out of labels" {
			t.Fatalf("expected failed/out of labels, got %v", result)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for failure report")
	}
}
