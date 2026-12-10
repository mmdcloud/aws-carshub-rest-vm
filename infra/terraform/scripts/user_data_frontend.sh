#!/bin/bash
set -e
exec > /var/log/user-data.log 2>&1

export DEBIAN_FRONTEND=noninteractive
export HOME=/root

sudo apt-get update -y
# Installing Nginx and curl
sudo apt-get install -y nginx curl

# Installing Node.js 20
curl -sL https://deb.nodesource.com/setup_20.x -o /tmp/nodesource_setup.sh
sudo bash /tmp/nodesource_setup.sh
sudo apt-get install -y nodejs
rm -f /tmp/nodesource_setup.sh

# Installing PM2
sudo npm i -g pm2

mkdir -p /home/ubuntu/nodeapp
cd /home/ubuntu
rm -rf /home/ubuntu/carshub-rest
# Checking out from Version Control
git clone https://github.com/mmdcloud/carshub-rest
cp -r /home/ubuntu/carshub-rest/src/frontend/. /home/ubuntu/nodeapp/
cd /home/ubuntu/nodeapp/

# Setting up env variables (CDN_URL is required by next.config.mjs images.remotePatterns)
cat > .env <<EOL
BASE_URL=${BASE_URL}
CDN_URL=${CDN_URL}
EOL

# Copying and enabling Nginx config
sudo cp -f scripts/default /etc/nginx/sites-available/default
sudo ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default
sudo nginx -t

# Installing dependencies & building Next.js app
sudo npm i
sudo npm run build

# Starting PM2 app & restarting Nginx
pm2 delete carshub-frontend >/dev/null 2>&1 || true
pm2 start ecosystem.config.js
sudo systemctl restart nginx
