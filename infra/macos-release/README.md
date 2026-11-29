# Archived macOS releases

This Terraform configuration retains the dedicated Storage bucket that held
direct downloads of the macOS dashboard. It enforces public access prevention
and removes the public viewer grant and the dedicated publisher. The bucket,
its contents, and the existing Terraform state are retained.

Applying this configuration makes previously shared download and update URLs
inaccessible. Coordinate the cutover with the availability of the Mac App Store
version. Users who installed a direct download will need to install the store
version to receive future updates.
