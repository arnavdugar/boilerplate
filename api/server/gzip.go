package server

import (
	"compress/gzip"
	"log/slog"
	"net/http"
	"strings"
)

func gzipResponses(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Add("Vary", "Accept-Encoding")
		if r.Method == http.MethodHead || r.Header.Get("Accept-Encoding") != "gzip" {
			next.ServeHTTP(w, r)
			return
		}
		response := &gzipResponseWriter{ResponseWriter: w}
		next.ServeHTTP(response, r)
		if response.writer != nil {
			if err := response.writer.Close(); err != nil {
				slog.ErrorContext(r.Context(), "finish gzip response", "error", err, "route", r.Pattern)
			}
		} else if response.pending != 0 {
			w.WriteHeader(response.pending)
		}
	})
}

type gzipResponseWriter struct {
	http.ResponseWriter
	committed bool
	pending   int
	writer    *gzip.Writer
}

func (w *gzipResponseWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (w *gzipResponseWriter) WriteHeader(status int) {
	if w.committed || w.pending != 0 {
		return
	}
	if status == http.StatusOK || status == http.StatusCreated {
		// Wait for the first JSON write to decide whether compression is worthwhile.
		w.pending = status
		return
	}
	w.committed = status >= 200 || status == http.StatusSwitchingProtocols
	w.ResponseWriter.WriteHeader(status)
}

func (w *gzipResponseWriter) Write(body []byte) (int, error) {
	if !w.committed {
		if w.pending == 0 {
			w.pending = http.StatusOK
		}
		header := w.Header()
		mediaType, _, _ := strings.Cut(header.Get("Content-Type"), ";")
		if len(body) >= 1024 && mediaType == "application/json" && header.Get("Content-Encoding") == "" {
			header.Del("Content-Length")
			header.Set("Content-Encoding", "gzip")
			w.writer = gzip.NewWriter(w.ResponseWriter)
		}
		w.ResponseWriter.WriteHeader(w.pending)
		w.pending = 0
		w.committed = true
	}
	if w.writer != nil {
		return w.writer.Write(body)
	}
	return w.ResponseWriter.Write(body)
}
