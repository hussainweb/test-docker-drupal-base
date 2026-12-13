#!/bin/bash
set -e

VARIANT=$1
DRUPAL_VERSION=$2

echo "===================================="
echo "Installing Drupal ${DRUPAL_VERSION} on ${VARIANT}"
echo "===================================="

# Use service name instead of container name
SERVICE="drupal"

# Set the web root path based on variant
if [[ "$VARIANT" == *"frankenphp"* ]]; then
    WEBROOT="/app"
else
    WEBROOT="/var/www/html"
fi

# Wait for the container to be fully ready with health checks
echo "Waiting for container to be ready..."
for i in {1..12}; do
    if docker compose exec -T $SERVICE sh -c 'exit 0' 2>/dev/null; then
        echo "Container is ready!"
        break
    fi
    if [ $i -eq 12 ]; then
        echo "Container failed to become ready after 60 seconds"
        docker compose ps
        docker compose logs
        exit 1
    fi
    echo "Waiting for container... ($i/12)"
    sleep 5
done

# Check if Drupal is already installed
INSTALLED=$(docker compose exec -T $SERVICE sh -c "if [ -f ${WEBROOT}/web/sites/default/settings.php ] && grep -q 'database' ${WEBROOT}/web/sites/default/settings.php 2>/dev/null; then echo 'yes'; else echo 'no'; fi" || echo "no")

if [ "$INSTALLED" = "yes" ]; then
    echo "Drupal appears to be already installed. Skipping installation."
    exit 0
fi

# Set proper permissions
echo "Setting up permissions..."
docker compose exec -T $SERVICE sh -c "mkdir -p ${WEBROOT}/web/sites/default/files && chmod -R 777 ${WEBROOT}/web/sites/default/files"
docker compose exec -T $SERVICE sh -c "chmod 777 ${WEBROOT}/web/sites/default"

# Drush 15 (Drupal 12) has no drush command: it adds its commands to Drupal's
# own vendor/bin/dr, and vendor/bin/drush only prints a notice and exits 1.
# A working "drush --version" tells the two command lines apart.
if docker compose exec -T -w "$WEBROOT" $SERVICE vendor/bin/drush --version >/dev/null 2>&1; then
    CLI="drush"
else
    CLI="dr"
fi
echo "Using vendor/bin/${CLI}"

# Install Drupal with a SQLite database file
echo "Installing Drupal with SQLite..."
if [ "$CLI" = "drush" ]; then
    docker compose exec -T -w "$WEBROOT" $SERVICE vendor/bin/drush site:install minimal \
        --db-url="sqlite://localhost/sites/default/files/.ht.sqlite" \
        --site-name="Drupal Test Site" \
        --account-name=admin \
        --account-pass=admin \
        --yes \
        --no-interaction
else
    # "dr install" always uses SQLite, at sites/default/files/.sqlite, and
    # names the account admin.
    docker compose exec -T -w "$WEBROOT" $SERVICE vendor/bin/dr install minimal \
        --site-name="Drupal Test Site" \
        --password=admin \
        --no-interaction
fi

# Verify installation
echo "Verifying Drupal installation..."
if [ "$CLI" = "drush" ]; then
    STATUS=$(docker compose exec -T -w "$WEBROOT" $SERVICE vendor/bin/drush status --format=json || echo "{}")
    BOOTSTRAP_PATTERN="bootstrap"
else
    # "dr status" has no JSON output and no bootstrap field. The default
    # theme comes from configuration, so it only shows on a working site.
    STATUS=$(docker compose exec -T -w "$WEBROOT" $SERVICE vendor/bin/dr status || echo "")
    BOOTSTRAP_PATTERN="Default theme"
fi

echo "Status output:"
echo "$STATUS"

# Check if bootstrap was successful
if echo "$STATUS" | grep -q "$BOOTSTRAP_PATTERN"; then
    echo "✓ Drupal installation completed successfully"
else
    echo "✗ Drupal installation may have issues"
    exit 1
fi

# Set permissions back to safer values but keep files directory writable
echo "Securing permissions..."
# sites/default should not be writable by web server (755)
docker compose exec -T $SERVICE sh -c "chmod 755 ${WEBROOT}/web/sites/default"
# Keep files directory fully writable (777) for testing - SQLite needs directory write access
docker compose exec -T $SERVICE sh -c "chmod -R 777 ${WEBROOT}/web/sites/default/files"

echo "===================================="
echo "Drupal installation complete"
echo "Admin user: admin"
echo "Admin pass: admin"
echo "===================================="
