#! /bin/bash
set -e
exec > /var/log/user-data.log 2>&1

export DEBIAN_FRONTEND=noninteractive
export HOME=/root

sudo apt-get update -y
# Installing Nginx, jq, unzip, curl
sudo apt-get install -y nginx jq unzip curl
# Installing AWS CLI v2 (awscli apt package is unavailable on Ubuntu 24.04)
if ! command -v aws >/dev/null 2>&1; then
  curl -sL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "/tmp/awscliv2.zip"
  unzip -q /tmp/awscliv2.zip -d /tmp
  sudo /tmp/aws/install
  rm -rf /tmp/aws /tmp/awscliv2.zip
fi

# Installing Node.js
curl -sL https://deb.nodesource.com/setup_20.x -o /tmp/nodesource_setup.sh
sudo bash /tmp/nodesource_setup.sh
sudo apt-get install -y nodejs
rm -f /tmp/nodesource_setup.sh

# Installing PM2 & Nest CLI
sudo npm i -g pm2 @nestjs/cli

mkdir -p /home/ubuntu/nodeapp
cd /home/ubuntu
rm -rf /home/ubuntu/carshub-rest
# Checking out from Version Control
git clone https://github.com/mmdcloud/carshub-rest
cp -r /home/ubuntu/carshub-rest/src/backend/api/. /home/ubuntu/nodeapp/
cd /home/ubuntu/nodeapp/

# Retrieve database credentials dynamically from Secrets Manager if SECRET_NAME is provided
DB_USER="${UN}"
DB_PASSWORD="${CREDS}"

if [ -n "${SECRET_NAME}" ]; then
  SECRET_PAYLOAD=$(aws secretsmanager get-secret-value --secret-id "${SECRET_NAME}" --region "${REGION}" --query SecretString --output text)
  RESOLVED_USER=$(echo "$SECRET_PAYLOAD" | jq -r '.username // empty')
  RESOLVED_PASS=$(echo "$SECRET_PAYLOAD" | jq -r '.password // empty')
  [ -n "$RESOLVED_USER" ] && DB_USER="$RESOLVED_USER"
  [ -n "$RESOLVED_PASS" ] && DB_PASSWORD="$RESOLVED_PASS"
fi

if [ -z "$DB_USER" ] || [ -z "$DB_PASSWORD" ]; then
  echo "ERROR: Database credentials could not be resolved" >&2
  exit 1
fi

cat > src/database.providers.ts <<EOL
import { Sequelize } from 'sequelize-typescript';
import { User } from './users/entities/user.entity';
import { Brand } from './brands/entities/brand.entity';
import { Buyer } from './buyers/entities/buyer.entity';
import { VehicleModel } from './vehicle-models/entities/vehicle-model.entity';
import { VehicleOwner } from './vehicle-owners/entities/vehicle-owner.entity';
import { ExtraService } from './extra-services/entities/extra-service.entity';
import { Order } from './orders/entities/order.entity';
import { Inventory } from './inventory/entities/inventory.entity';
import { InventoryImage } from './inventory/entities/inventory-image.entity';

export const databaseProviders = [
    {
        provide: 'SEQUELIZE',
        useFactory: async () => {
            const sequelize = new Sequelize({
                dialect: 'mysql',
                host: "${DB_PATH}",
                port: 3306,
                username: "$DB_USER",
                password: "$DB_PASSWORD",
                database: '${DB_NAME}',
            });
            sequelize.addModels([
                User, Brand, Buyer, VehicleModel, VehicleOwner, ExtraService,
                Order, Inventory, InventoryImage
            ]);
            await sequelize.sync({
                force: false,
            });
            return sequelize;
        },
    },
];

EOL

# Copying and enabling Nginx config
sudo cp -f scripts/default /etc/nginx/sites-available/default
sudo ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default
sudo nginx -t

# Installing dependencies & building NestJS app
sudo npm i
sudo npm run build

# Starting PM2 app & restarting Nginx
pm2 delete carshub-backend >/dev/null 2>&1 || true
pm2 start dist/main.js --name carshub-backend
sudo systemctl restart nginx
