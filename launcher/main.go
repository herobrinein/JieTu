package main

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"time"
)

const (
	defaultPort = 4173
	idleLimit   = 10 * time.Minute
	readyPath   = "/_jietu/ready"
	sessionPath = "/_jietu/session.js"
	sessionJS   = `(() => {
  const ping = () => fetch('/_jietu/ready', {cache: 'no-store'}).catch(() => {});
  ping();
  setInterval(ping, 30000);
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) ping();
  });
})();`
)

type site struct {
	files    map[string]*zip.File
	page     []byte
	identity string
}

func loadSite(archive *zip.ReadCloser) (*site, error) {
	page, err := fs.ReadFile(archive, "index.html")
	if err != nil {
		return nil, err
	}
	script := []byte(`<script defer src="` + sessionPath + `"></script></head>`)
	page = bytes.Replace(page, []byte("</head>"), script, 1)
	result := &site{files: make(map[string]*zip.File, len(archive.File)), page: page}
	digest := sha256.New()
	for _, file := range archive.File {
		if file.FileInfo().IsDir() {
			continue
		}
		result.files[file.Name] = file
		fmt.Fprintf(digest, "%s\x00%d\x00%d\n", file.Name, file.CRC32, file.UncompressedSize64)
	}
	for _, name := range []string{"app.js", "style.css", "data/index.json.gz", "data/catalog.json.gz"} {
		if result.files[name] == nil {
			return nil, fmt.Errorf("缺少网页资源 %s", name)
		}
	}
	result.identity = fmt.Sprintf("JieTu Web launcher v1 %x", digest.Sum(nil))
	return result, nil
}

func (s *site) serve(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Referrer-Policy", "strict-origin-when-cross-origin")
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	switch r.URL.Path {
	case readyPath:
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		fmt.Fprint(w, s.identity)
		return
	case sessionPath:
		w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		fmt.Fprint(w, sessionJS)
		return
	case "/", "/index.html":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		http.ServeContent(w, r, "index.html", time.Time{}, bytes.NewReader(s.page))
		return
	}
	file := s.files[strings.TrimPrefix(r.URL.Path, "/")]
	if file == nil {
		http.NotFound(w, r)
		return
	}
	reader, err := file.Open()
	if err != nil {
		http.Error(w, "Unable to read site asset", http.StatusInternalServerError)
		return
	}
	defer reader.Close()
	etag := fmt.Sprintf(`"%08x-%x"`, file.CRC32, file.UncompressedSize64)
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("ETag", etag)
	if r.Header.Get("If-None-Match") == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	if strings.HasSuffix(file.Name, ".json.gz") {
		// Let the browser decompress these assets even on browsers without DecompressionStream.
		w.Header().Set("Content-Encoding", "gzip")
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
	} else {
		contentType := mime.TypeByExtension(path.Ext(file.Name))
		if strings.HasSuffix(file.Name, ".js") {
			contentType = "text/javascript; charset=utf-8"
		}
		w.Header().Set("Content-Type", contentType)
	}
	w.Header().Set("Content-Length", fmt.Sprint(file.UncompressedSize64))
	if r.Method == http.MethodGet {
		if _, err := io.Copy(w, reader); err != nil && r.Context().Err() == nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
}

func findListener(port int, identity string) (net.Listener, string, error) {
	client := &http.Client{
		Transport:     &http.Transport{DisableKeepAlives: true},
		Timeout:       550 * time.Millisecond,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	for candidate := port; candidate < port+10 && candidate <= 65535; candidate++ {
		host := fmt.Sprintf("127.0.0.1:%d", candidate)
		address := "http://" + host + "/"
		listener, err := net.Listen("tcp4", host)
		if err == nil {
			return listener, address, nil
		}
		response, err := client.Get("http://" + host + readyPath)
		if err != nil {
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(response.Body, 256))
		response.Body.Close()
		if readErr == nil && response.StatusCode == http.StatusOK && string(body) == identity {
			return nil, address, nil
		}
	}
	return nil, "", errors.New("本机地图端口均已被占用，请稍后再启动。")
}

func run() error {
	noBrowser := flag.Bool("no-browser", false, "start without opening the browser")
	port := flag.Int("port", defaultPort, "first port to try on 127.0.0.1")
	flag.Parse()
	if *port < 1024 || *port > 65535 {
		return errors.New("端口必须在 1024 到 65535 之间。")
	}

	executable, err := os.Executable()
	if err != nil {
		return err
	}
	assetDir := filepath.Dir(executable)
	if runtime.GOOS == "darwin" {
		assetDir = filepath.Join(assetDir, "..", "Resources")
	}
	archive, err := zip.OpenReader(filepath.Join(assetDir, "site.zip"))
	if err != nil {
		return fmt.Errorf("打不开界图网页资源，请完整解压界图安装包。\n%w", err)
	}
	defer archive.Close()
	site, err := loadSite(archive)
	if err != nil {
		return fmt.Errorf("界图网页资源不完整，请重新解压。\n%w", err)
	}
	listener, address, err := findListener(*port, site.identity)
	if err != nil {
		return err
	}

	fmt.Fprintln(os.Stdout, address)
	if listener == nil {
		if *noBrowser {
			return nil
		}
		return openBrowser(address)
	}

	var lastSeen atomic.Int64
	lastSeen.Store(time.Now().UnixNano())
	server := &http.Server{
		ReadHeaderTimeout: 4 * time.Second,
		IdleTimeout:       45 * time.Second,
		MaxHeaderBytes:    32 * 1024,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Host != listener.Addr().String() {
				http.Error(w, "Local access only", http.StatusForbidden)
				return
			}
			lastSeen.Store(time.Now().UnixNano())
			site.serve(w, r)
		}),
	}
	done := make(chan error, 1)
	go func() { done <- server.Serve(listener) }()
	defer server.Close()

	if !*noBrowser {
		if err := openBrowser(address); err != nil {
			return fmt.Errorf("无法打开默认浏览器。\n%w", err)
		}
	}

	signals, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case err := <-done:
			if errors.Is(err, http.ErrServerClosed) {
				return nil
			}
			return err
		case <-signals.Done():
			return nil
		case <-ticker.C:
			if time.Since(time.Unix(0, lastSeen.Load())) > idleLimit {
				return nil
			}
		}
	}
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		showError(err.Error())
		os.Exit(1)
	}
}
