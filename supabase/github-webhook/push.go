package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handlePush(event *github.PushEvent) {
	log.Println("Push:", event.GetRef())
}
