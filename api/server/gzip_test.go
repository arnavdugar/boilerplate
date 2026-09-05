package server

import (
	"bytes"
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestGzipResponsesPreservesJSON(t *testing.T) {
	body := strings.Repeat("a", 1024)
	handler := gzipResponses(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Content-Length", "1026")
		w.WriteHeader(http.StatusCreated)
		io.WriteString(w, "\""+body)
		io.WriteString(w, "\"")
	}))
	request := httptest.NewRequest("GET", "/", nil)
	request.Header.Set("Accept-Encoding", "gzip")
	response := httptest.NewRecorder()

	handler.ServeHTTP(response, request)

	header := response.Result().Header
	assert.Equal(t, http.StatusCreated, response.Code)
	assert.Equal(t, "gzip", header.Get("Content-Encoding"))
	assert.Empty(t, header.Get("Content-Length"))
	reader, err := gzip.NewReader(bytes.NewReader(response.Body.Bytes()))
	require.NoError(t, err)
	defer reader.Close()
	decoded, err := io.ReadAll(reader)
	require.NoError(t, err)
	assert.Equal(t, "\""+body+"\"", string(decoded))
}

func TestGzipResponsesPassThrough(t *testing.T) {
	large := strings.Repeat(" ", 1024)
	for _, tc := range []struct {
		accept   string
		body     string
		encoding string
		name     string
		status   int
	}{{
		accept: "gzip",
		body:   "{}",
		name:   "small JSON",
		status: http.StatusOK,
	}, {
		accept: "gzip;q=0",
		body:   large,
		name:   "client refuses gzip",
		status: http.StatusOK,
	}, {
		body:   large,
		name:   "identity",
		status: http.StatusOK,
	}, {
		accept:   "gzip",
		body:     large,
		encoding: "br",
		name:     "preencoded",
		status:   http.StatusOK,
	}, {
		accept: "gzip",
		name:   "empty created",
		status: http.StatusCreated,
	}, {
		accept: "gzip",
		body:   large,
		name:   "error",
		status: http.StatusBadRequest,
	}} {
		t.Run(tc.name, func(t *testing.T) {
			handler := gzipResponses(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				if tc.encoding != "" {
					w.Header().Set("Content-Encoding", tc.encoding)
				}
				w.WriteHeader(tc.status)
				if tc.body != "" {
					io.WriteString(w, tc.body)
				}
			}))
			request := httptest.NewRequest("GET", "/", nil)
			request.Header.Set("Accept-Encoding", tc.accept)
			response := httptest.NewRecorder()

			handler.ServeHTTP(response, request)

			assert.Equal(t, tc.status, response.Code)
			assert.Equal(t, "Accept-Encoding", response.Result().Header.Get("Vary"))
			assert.Equal(t, tc.encoding, response.Result().Header.Get("Content-Encoding"))
			assert.Equal(t, tc.body, response.Body.String())
		})
	}
}
