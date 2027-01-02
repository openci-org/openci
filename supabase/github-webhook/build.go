package main

import "log"

type BuildRequest struct {
	DeliveryID     string
	RepositoryID   int64
	InstallationID int64
	Repository     string
	Branch         string
	HeadBranch     string
	HeadSHA        string
	PullNumber     int
	ReleaseID      int64
}

func handleBuild(request BuildRequest) {
	log.Printf("%+v", request)
}
