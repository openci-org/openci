package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handlePush(event *github.PushEvent) {
	repo := event.GetRepo().GetFullName()
	ref := event.GetRef()
	sha := event.GetAfter()

	log.Println(repo, ref, sha)
}
