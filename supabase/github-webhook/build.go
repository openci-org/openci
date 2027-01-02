package main

import "log"

type BuildRequest struct {
	DeliveryID string
	Repository string
	Branch     string
	HeadBranch string
	HeadSHA    string
	PullNumber int
	ReleaseID  int64
}

func handleBuild(request BuildRequest) {
	log.Printf("%+v", request)
}
