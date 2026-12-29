ENV ?= dev

ifeq ($(filter $(ENV),dev prod),)
$(error ENV must be dev or prod)
endif

# Your current public IP, and the newest commit on main (CI publishes an image for it)
MY_IP     ?= $(shell curl -fsS https://checkip.amazonaws.com)
IMAGE_TAG ?= $(shell git ls-remote origin refs/heads/main | cut -f1)

TF   = terraform -chdir=infra/envs/$(ENV)
VARS = -var="my_ip=$(MY_IP)" -var="image_tag=$(IMAGE_TAG)"

.PHONY: init plan up down

init:
	$(TF) init -input=false

plan: init
	$(TF) plan $(VARS)

up: init
	$(TF) apply $(VARS)

down: init
	$(TF) destroy $(VARS)
