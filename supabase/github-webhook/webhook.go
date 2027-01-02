package main

import (
	"log"
	"net/http"
	"strings"

	"github.com/google/go-github/v94/github"
)

func handleWebhook(secret string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		signature := r.Header.Get(github.SHA256SignatureHeader)
		if !strings.HasPrefix(signature, "sha256=") {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		body, err := github.ValidatePayload(r, []byte(secret))
		if err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		event, err := github.ParseWebHook(github.WebHookType(r), body)
		if err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}

		deliveryID := github.DeliveryID(r)
		switch e := event.(type) {
		case *github.PushEvent:
			handlePush(e, deliveryID)
		case *github.PullRequestEvent:
			handlePullRequest(e, deliveryID)
		case *github.ReleaseEvent:
			handleRelease(e, deliveryID)
		default:
			log.Printf("%T", event)
		}

		w.WriteHeader(http.StatusNoContent)
	}
}
