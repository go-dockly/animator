// tools/mixamograb/main.go
//
// Bulk-download Mixamo animations via the internal API.
// Defaults match the common “clean” settings used by the browser gist:
//
//	format=fbx7, skin=false, fps=30, reducekf=0, inplace when possible.
//
// Usage:
//
//	export MIXAMO_TOKEN=...          # or -token=
//	go run ./tools/mixamograb -character=<uuid> -out=assets/mixamo_todo
//
// How to get the token + character id:
//  1. Log into https://www.mixamo.com
//  2. Open DevTools → Network, click any animation so it loads
//  3. Find a request to /api/v1/...  → Authorization: Bearer <token>
//  4. Character id appears in product URLs or in the request that applies
//     an animation to your character (look for character_id=...).
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	apiBase = "https://www.mixamo.com/api/v1"
	apiKey  = "mixamo2"
)

type preferences struct {
	Format   string `json:"format"`
	Skin     string `json:"skin"`
	FPS      string `json:"fps"`
	ReduceKF string `json:"reducekf"`
}

type exportBody struct {
	CharacterID string        `json:"character_id"`
	GmsHash     []interface{} `json:"gms_hash"`
	Preferences preferences   `json:"preferences"`
	ProductName string        `json:"product_name"`
	Type        string        `json:"type"`
}

type productList struct {
	Results    []product `json:"results"`
	Pagination struct {
		Page     int `json:"page"`
		NumPages int `json:"num_pages"`
		Total    int `json:"total"`
	} `json:"pagination"`
}

type product struct {
	ID          string `json:"id"`
	Description string `json:"description"`
	Type        string `json:"type"` // "Motion" or "MotionPack"
	Name        string `json:"name"`
}

type productDetail struct {
	Details struct {
		GmsHash interface{} `json:"gms_hash"`
	} `json:"details"`
	Type string `json:"type"`
	Name string `json:"name"`
}

type monitorResp struct {
	Status    string `json:"status"` // completed | processing | failed
	Message   string `json:"message"`
	JobResult string `json:"job_result"`
}

var (
	token     = flag.String("token", envOr("MIXAMO_TOKEN", ""), "Bearer token (or MIXAMO_TOKEN env)")
	character = flag.String("character", envOr("MIXAMO_CHARACTER", ""), "Character UUID (or MIXAMO_CHARACTER env)")
	outDir    = flag.String("out", "assets/mixamo_todo", "Output directory for .fbx files")
	skin      = flag.Bool("skin", false, "Include skin (default false = without skin)")
	fps       = flag.Int("fps", 30, "Frames per second (24/30/60)")
	reducekf  = flag.String("reducekf", "0", "Keyframe reduction: 0=none, 1=uniform, 2=non-uniform")
	inplace   = flag.Bool("inplace", true, "Prefer in-place when the motion supports it")
	query     = flag.String("query", "", "Search query (empty = all)")
	startPage = flag.Int("start", 1, "First page")
	endPage   = flag.Int("end", 0, "Last page (0 = all)")
	limit     = flag.Int("limit", 96, "Items per page (Mixamo max ~96)")
	skipPacks = flag.Bool("skip-packs", true, "Skip MotionPacks")
	dryRun    = flag.Bool("dry-run", false, "List what would be downloaded, do not export")
	retries   = flag.Int("retries", 2, "Retries per animation after failure")
	pollEvery = flag.Duration("poll", 2*time.Second, "Monitor poll interval")
	client    = &http.Client{Timeout: 120 * time.Second}
)

func envOr(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func main() {
	flag.Parse()
	if *token == "" || *character == "" {
		fmt.Fprintln(os.Stderr, "need -token (or MIXAMO_TOKEN) and -character (or MIXAMO_CHARACTER)")
		flag.Usage()
		os.Exit(2)
	}
	if err := os.MkdirAll(*outDir, 0o755); err != nil {
		fatal(err)
	}

	prefs := preferences{
		Format:   "fbx7",
		Skin:     strconv.FormatBool(*skin),
		FPS:      strconv.Itoa(*fps),
		ReduceKF: *reducekf,
	}

	page := *startPage
	exported, skipped, failed := 0, 0, 0
	for {
		if *endPage > 0 && page > *endPage {
			break
		}
		list, err := listProducts(page, *limit, *query)
		if err != nil {
			fatal(err)
		}
		if len(list.Results) == 0 {
			break
		}
		fmt.Printf("page %d/%d  (%d items)\n", list.Pagination.Page, list.Pagination.NumPages, len(list.Results))

		for _, p := range list.Results {
			name := cleanName(firstNonEmpty(p.Description, p.Name, p.ID))
			if p.Type == "MotionPack" || strings.Contains(name, ",") {
				if *skipPacks {
					fmt.Printf("  skip pack  %s\n", name)
					skipped++
					continue
				}
			}
			path := filepath.Join(*outDir, name+".fbx")
			if _, err := os.Stat(path); err == nil {
				fmt.Printf("  exists     %s\n", name)
				skipped++
				continue
			}
			if *dryRun {
				fmt.Printf("  would      %s\n", name)
				continue
			}

			var lastErr error
			for attempt := 0; attempt <= *retries; attempt++ {
				if attempt > 0 {
					fmt.Printf("  retry %d   %s\n", attempt, name)
					time.Sleep(3 * time.Second)
				}
				err := downloadOne(p.ID, *character, name, path, prefs)
				if err == nil {
					exported++
					fmt.Printf("  ok         %s\n", name)
					lastErr = nil
					break
				}
				lastErr = err
			}
			if lastErr != nil {
				failed++
				fmt.Printf("  FAIL       %s: %v\n", name, lastErr)
			}
		}

		if list.Pagination.Page >= list.Pagination.NumPages {
			break
		}
		page++
	}
	fmt.Printf("done: exported=%d skipped=%d failed=%d → %s\n", exported, skipped, failed, *outDir)
}

func listProducts(page, limit int, query string) (*productList, error) {
	u := fmt.Sprintf("%s/products?page=%d&limit=%d&order=&type=Motion%%2CMotionPack&query=%s",
		apiBase, page, limit, url.QueryEscape(query))
	var out productList
	if err := getJSON(u, &out); err != nil {
		return nil, err
	}
	return &out, nil
}

func downloadOne(animID, charID, productName, dest string, prefs preferences) error {
	// 1. product details → gms_hash
	detailURL := fmt.Sprintf("%s/products/%s?similar=0&character_id=%s", apiBase, animID, charID)
	var det productDetail
	if err := getJSON(detailURL, &det); err != nil {
		return fmt.Errorf("product: %w", err)
	}
	gms, err := normalizeGmsHash(det.Details.GmsHash, *inplace)
	if err != nil {
		return err
	}

	// 2. start export
	body := exportBody{
		CharacterID: charID,
		GmsHash:     []interface{}{gms},
		Preferences: prefs,
		ProductName: productName,
		Type:        "Motion",
	}
	if err := postJSON(apiBase+"/animations/export", body, nil); err != nil {
		return fmt.Errorf("export: %w", err)
	}

	// 3. poll monitor until completed
	var jobURL string
	for {
		time.Sleep(*pollEvery)
		var mon monitorResp
		u := fmt.Sprintf("%s/characters/%s/monitor", apiBase, charID)
		if err := getJSON(u, &mon); err != nil {
			return fmt.Errorf("monitor: %w", err)
		}
		switch mon.Status {
		case "completed":
			jobURL = mon.JobResult
			goto done
		case "processing":
			continue
		default:
			return fmt.Errorf("monitor status %q: %s", mon.Status, mon.Message)
		}
	}
done:
	if jobURL == "" {
		return fmt.Errorf("empty job_result")
	}

	// 4. download the FBX
	return downloadFile(jobURL, dest)
}

// gms_hash comes back as an object; params is an array of [name, value] pairs.
// We flatten params to the comma-separated string the export endpoint expects
// and force inplace when requested and present.
func normalizeGmsHash(raw interface{}, wantInPlace bool) (map[string]interface{}, error) {
	b, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	var m map[string]interface{}
	if err := json.Unmarshal(b, &m); err != nil {
		return nil, fmt.Errorf("gms_hash: %w", err)
	}

	// flatten params
	if params, ok := m["params"].([]interface{}); ok {
		vals := make([]string, 0, len(params))
		for _, p := range params {
			if pair, ok := p.([]interface{}); ok && len(pair) >= 2 {
				vals = append(vals, fmt.Sprint(pair[1]))
			}
		}
		m["params"] = strings.Join(vals, ",")
	}

	if wantInPlace {
		if _, ok := m["inplace"]; ok {
			m["inplace"] = true
		}
	}
	return m, nil
}

func downloadFile(srcURL, dest string) error {
	req, err := http.NewRequest("GET", srcURL, nil)
	if err != nil {
		return err
	}
	// Do NOT add Authorization here – the URL is already pre-signed by Mixamo.
	// Adding Bearer makes S3 return 400 Bad Request.
	req.Header.Set("User-Agent", "mixamograb/1.0")

	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("download %s: %s – %s", srcURL, resp.Status, body)
	}
	f, err := os.Create(dest)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = io.Copy(f, resp.Body)
	return err
}

func getJSON(u string, dest interface{}) error {
	req, err := http.NewRequest("GET", u, nil)
	if err != nil {
		return err
	}
	setHeaders(req)
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 401 {
		return fmt.Errorf("401 unauthorized – token expired?")
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("%s: %s", resp.Status, body)
	}
	return json.NewDecoder(resp.Body).Decode(dest)
}

func postJSON(u string, body, dest interface{}) error {
	b, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequest("POST", u, strings.NewReader(string(b)))
	if err != nil {
		return err
	}
	setHeaders(req)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Requested-With", "XMLHttpRequest")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 401 {
		return fmt.Errorf("401 unauthorized – token expired?")
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		raw, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("%s: %s", resp.Status, raw)
	}
	if dest != nil {
		return json.NewDecoder(resp.Body).Decode(dest)
	}
	io.Copy(io.Discard, resp.Body)
	return nil
}

func setHeaders(req *http.Request) {
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Authorization", "Bearer "+*token)
	req.Header.Set("X-Api-Key", apiKey)
}

var badName = regexp.MustCompile(`[\\/:*?"<>|\s]+`)

func cleanName(s string) string {
	s = strings.TrimSpace(s)
	s = badName.ReplaceAllString(s, "_")
	s = strings.Trim(s, "._")
	if s == "" {
		s = "unnamed"
	}
	return s
}

func firstNonEmpty(ss ...string) string {
	for _, s := range ss {
		if strings.TrimSpace(s) != "" {
			return s
		}
	}
	return ""
}

func fatal(err error) {
	fmt.Fprintln(os.Stderr, err)
	os.Exit(1)
}
