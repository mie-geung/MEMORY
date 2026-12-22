package post

import (
	"crypto/sha256"
	"encoding/base64"
	"html/template"
	"net/http"
	"strings"
)

// 링크를 웹에서 열었을 때의 안내. 바깥 스크립트와 방문 기록 도구가 없다.
// 주소의 # 뒤(열쇠)는 서버로 오지 않는다. 아래 스크립트가 앱을 여는 주소로만 옮긴다.
const pageStyle = `body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;` +
	`justify-content:center;background:#f2f1ee;color:#111;font:16px/1.6 -apple-system,sans-serif;text-align:center}` +
	`main{padding:24px}h1{font-size:26px;margin:0 0 8px}p{margin:0 0 28px;color:#6b6b70}` +
	`a{display:block;margin:12px auto;padding:14px 28px;border-radius:99px;color:#111;text-decoration:none}` +
	`#open{background:#111;color:#fff}`

const pageScript = `document.getElementById('open').href='memory:/'+location.pathname+location.hash`

var page = template.Must(template.New("page").Parse(`<!doctype html>
<html lang="{{.Lang}}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex">
<title>MEMORY</title>
<style>{{.Style}}</style>
</head>
<body>
<main>
<h1>{{.Title}}</h1>
<p>{{.Text}}</p>
<a id="open" href="#">{{.Open}}</a>
{{if .Store}}<a href="{{.Store}}">{{.Get}}</a>{{end}}
</main>
<script>{{.Script}}</script>
</body>
</html>
`))

type pageText struct{ Title, Text, Open, Get string }

var pageTexts = map[string]map[string]pageText{
	"i": {
		"ko": {"친구가 초대했어요", "MEMORY 앱에서 열면 친구가 될 수 있어요.", "앱에서 열기", "앱 받기"},
		"en": {"A friend invited you", "Open this in the MEMORY app to become friends.", "Open in app", "Get the app"},
	},
	"l": {
		"ko": {"사진이 도착했어요", "MEMORY 앱에서 열면 사진의 앞면과 뒷면을 볼 수 있어요.", "앱에서 열기", "앱 받기"},
		"en": {"A photo is here for you", "Open this in the MEMORY app to see both sides.", "Open in app", "Get the app"},
	},
}

func sourceHash(text string) string {
	sum := sha256.Sum256([]byte(text))
	return "'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) + "'"
}

func (s *Server) webRoutes(mux *http.ServeMux) {
	policy := "default-src 'none'; style-src " + sourceHash(pageStyle) + "; script-src " + sourceHash(pageScript) +
		"; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
	for kind, texts := range pageTexts {
		// 번호가 맞는지는 여기서 말하지 않는다. 앱이 확인한다.
		mux.HandleFunc("GET /"+kind+"/{id}", func(w http.ResponseWriter, r *http.Request) {
			lang := "en"
			if strings.HasPrefix(strings.ToLower(r.Header.Get("Accept-Language")), "ko") {
				lang = "ko"
			}
			h := w.Header()
			h.Set("Content-Type", "text/html; charset=utf-8")
			h.Set("Content-Security-Policy", policy)
			h.Set("Vary", "Accept-Language")
			err := page.Execute(w, struct {
				pageText
				Lang, Store string
				Style       template.CSS
				Script      template.JS
			}{texts[lang], lang, s.cfg.StoreURL, pageStyle, pageScript})
			if err != nil {
				s.log.Error("page failed", "error", err)
			}
		})
	}

	file := func(path string, on bool, body any) {
		mux.HandleFunc("GET "+path, func(w http.ResponseWriter, r *http.Request) {
			if !on {
				s.fail(w, r, errNotFound)
				return
			}
			reply(w, http.StatusOK, body)
		})
	}
	file("/.well-known/apple-app-site-association", s.cfg.AppleAppID != "", map[string]any{
		"applinks": map[string]any{"details": []any{map[string]any{
			"appIDs":     []string{s.cfg.AppleAppID},
			"components": []any{map[string]string{"/": "/i/*"}, map[string]string{"/": "/l/*"}},
		}}},
	})
	file("/.well-known/assetlinks.json", s.cfg.AndroidFingerprint != "", []any{map[string]any{
		"relation": []string{"delegate_permission/common.handle_all_urls"},
		"target": map[string]any{
			"namespace":                "android_app",
			"package_name":             "app.mie.memory",
			"sha256_cert_fingerprints": []string{s.cfg.AndroidFingerprint},
		},
	}})
}
