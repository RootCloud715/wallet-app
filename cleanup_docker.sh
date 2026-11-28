#!/bin/bash

echo "Stopping all running containers..."
docker stop $(docker ps -q) 2>/dev/null

echo "Removing all containers..."
docker rm $(docker ps -a -q) 2>/dev/null

echo "Removing all Docker images..."
docker rmi -f $(docker images -a -q) 2>/dev/null

echo "Cleaning up unused build cache and networks..."
docker system prune -f

echo "Done! Your WSL Docker environment is clean."

