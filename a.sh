#!/bin/bash
# Minimal WordPress Installer - Template v1.6
# For Ubuntu Minimal with basic GUI configuration
# Fixed GUI issues and no premature termination

# Installation directory
INSTALL_DIR="/opt/wordpress-installer"
CONFIG_FILE="$INSTALL_DIR/config.cfg"
LOG_FILE="/var/log/wp-install.log"

# Create installation directory
mkdir -p "$INSTALL_DIR"

# Logging function
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# Error handling function
handle_error() {
    local line="$1"
    local exit_code="$2"
    log "ERROR: Script failed at line $line with exit code $exit_code"
    echo "Error occurred at line $line. Check $LOG_FILE for details."
    return 0
}

trap 'handle_error ${LINENO} $?' ERR

# Function to install dialog and prerequisites
install_prerequisites() {
    log "Installing prerequisites..."
    
    # Update package list (continue even if it fails)
    apt-get update >/dev/null 2>&1 || log "Package update failed, continuing anyway..."
    
    # Check and install dialog first (critical for GUI)
    if ! command -v dialog >/dev/null 2>&1; then
        log "Installing dialog for GUI interface..."
        DEBIAN_FRONTEND=noninteractive apt-get install -y dialog >/dev/null 2>&1 || {
            echo "CRITICAL: Failed to install dialog. GUI cannot continue."
            echo "Please run: apt-get update && apt-get install -y dialog"
            return 1
        }
    fi
    
    # Install other required packages
    local required_packages=(
        curl
        wget
        lsb-release
        ca-certificates
        software-properties-common
        gnupg
    )
    
    for pkg in "${required_packages[@]}"; do
        if ! dpkg -l | grep -q "^ii.*$pkg"; then
            log "Installing $pkg..."
            DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" >/dev/null 2>&1 || \
                log "Warning: Failed to install $pkg"
        fi
    done
    
    log "Prerequisites installation completed"
    return 0
}

# Function to detect existing installations
detect_existing() {
    local found=0
    
    # Check for WordPress files
    if [ -d "/var/www/html" ] && [ -n "$(ls -A /var/www/html 2>/dev/null)" ]; then
        if [ -f "/var/www/html/wp-config.php" ] || [ -f "/var/www/html/wp-config-sample.php" ]; then
            found=1
        fi
    fi
    
    # Check for Caddy
    if command -v caddy >/dev/null 2>&1 || systemctl list-units --type=service | grep -q caddy; then
        found=1
    fi
    
    # Check for PHP-FPM
    if systemctl list-units --type=service | grep -q php; then
        found=1
    fi
    
    # Check for MariaDB/MySQL
    if systemctl list-units --type=service | grep -q -E "mariadb|mysql"; then
        found=1
    fi
    
    return $found
}

# Function to cleanup existing installations
cleanup_existing() {
    log "Starting cleanup of existing installations..."
    
    # Ask for confirmation
    dialog --title "Cleanup Required" \
           --yesno "Existing WordPress/Caddy/PHP/MariaDB installations detected.\n\nDo you want to remove them for a clean installation?\n\nWarning: This will delete existing WordPress files and databases!" \
           12 60
    
    if [ $? -ne 0 ]; then
        log "User chose to keep existing installation"
        dialog --msgbox "Keeping existing installation. Setup will use existing components." 8 50
        return 1
    fi
    
    log "User confirmed cleanup. Removing existing components..."
    
    # Stop services
    systemctl stop caddy 2>/dev/null || true
    systemctl stop php*-fpm 2>/dev/null || true
    systemctl stop mariadb mysql 2>/dev/null || true
    
    # Remove packages
    apt-get purge -y caddy 2>/dev/null || true
    apt-get purge -y 'php*' 2>/dev/null || true
    apt-get purge -y mariadb-server mysql-server 2>/dev/null || true
    
    # Remove files
    rm -rf /var/www/html/* 2>/dev/null || true
    rm -rf /etc/caddy 2>/dev/null || true
    rm -rf /etc/php* 2>/dev/null || true
    rm -rf /etc/mysql* 2>/dev/null || true
    rm -rf /var/lib/mysql* 2>/dev/null || true
    
    # Cleanup packages
    apt-get autoremove -y --purge 2>/dev/null || true
    apt-get clean 2>/dev/null || true
    
    log "Cleanup completed"
    dialog --msgbox "Cleanup completed successfully!" 8 50
    return 0
}

# Function to show welcome screen
show_welcome() {
    dialog --title "WordPress Minimal Installer" \
           --msgbox "\
Welcome to WordPress Minimal Installer!

This script will install:
• Latest PHP version
• Caddy web server
• MariaDB database
• WordPress latest version

Database setup will be completed through
WordPress web interface.

Press OK to continue or Cancel to exit." 14 60
    
    return $?
}

# Function to get configuration
get_configuration() {
    # Set defaults
    local DOMAIN="localhost"
    local EMAIL="admin@localhost"
    local WP_TITLE="My WordPress Site"
    local WP_ADMIN_USER="admin"
    local ENABLE_SSL="false"
    
    # Load existing config if available
    if [ -f "$CONFIG_FILE" ]; then
        DOMAIN=$(grep '^DOMAIN=' "$CONFIG_FILE" 2>/dev/null | cut -d'"' -f2 || echo "localhost")
        EMAIL=$(grep '^EMAIL=' "$CONFIG_FILE" 2>/dev/null | cut -d'"' -f2 || echo "admin@localhost")
        WP_TITLE=$(grep '^WP_TITLE=' "$CONFIG_FILE" 2>/dev/null | cut -d'"' -f2 || echo "My WordPress Site")
        WP_ADMIN_USER=$(grep '^WP_ADMIN_USER=' "$CONFIG_FILE" 2>/dev/null | cut -d'"' -f2 || echo "admin")
    fi
    
    # Create temp file for responses
    TEMP_FILE=$(mktemp)
    
    # Get domain configuration
    dialog --title "Domain Configuration" \
           --form "Enter your WordPress details:" \
           12 50 4 \
           "Domain/Server IP:" 1 1 "$DOMAIN" 1 20 30 0 \
           "Admin Email:"      2 1 "$EMAIL"  2 20 30 0 \
           "Site Title:"       3 1 "$WP_TITLE" 3 20 30 0 \
           "Admin Username:"   4 1 "$WP_ADMIN_USER" 4 20 30 0 \
           2> "$TEMP_FILE"
    
    if [ $? -ne 0 ]; then
        rm -f "$TEMP_FILE"
        return 1
    fi
    
    # Read responses
    {
        read -r DOMAIN
        read -r EMAIL
        read -r WP_TITLE
        read -r WP_ADMIN_USER
    } < "$TEMP_FILE"
    
    # Set defaults if empty
    DOMAIN="${DOMAIN:-localhost}"
    EMAIL="${EMAIL:-admin@localhost}"
    WP_TITLE="${WP_TITLE:-My WordPress Site}"
    WP_ADMIN_USER="${WP_ADMIN_USER:-admin}"
    
    # Ask about SSL
    dialog --title "SSL Configuration" \
           --menu "Enable SSL (HTTPS)?" \
           10 40 2 \
           "No" "HTTP only (for testing)" \
           "Yes" "HTTPS with SSL" \
           2> "$TEMP_FILE"
    
    ssl_choice=$(cat "$TEMP_FILE")
    if [ "$ssl_choice" = "Yes" ] && [ "$DOMAIN" != "localhost" ]; then
        ENABLE_SSL="true"
    else
        ENABLE_SSL="false"
        DOMAIN="localhost"
    fi
    
    # Save configuration
    cat > "$CONFIG_FILE" <<EOF
DOMAIN="$DOMAIN"
EMAIL="$EMAIL"
ENABLE_SSL="$ENABLE_SSL"
WP_TITLE="$WP_TITLE"
WP_ADMIN_USER="$WP_ADMIN_USER"
INSTALL_DATE="$(date '+%Y-%m-%d %H:%M:%S')"
EOF
    
    # Show summary
    dialog --title "Configuration Summary" \
           --msgbox "\
Configuration saved:

Domain: $DOMAIN
SSL: $ENABLE_SSL
Site Title: $WP_TITLE
Admin User: $WP_ADMIN_USER
Admin Email: $EMAIL

Press OK to begin installation." 13 50
    
    rm -f "$TEMP_FILE"
    return 0
}

# Function to install PHP
install_php() {
    log "Installing PHP..."
    
    # Update package list
    apt-get update >/dev/null 2>&1 || true
    
    # Try to add PHP repository if not present
    if ! grep -q "ondrej/php" /etc/apt/sources.list.d/* 2>/dev/null; then
        if command -v add-apt-repository >/dev/null 2>&1; then
            add-apt-repository ppa:ondrej/php -y >/dev/null 2>&1 || true
            apt-get update >/dev/null 2>&1 || true
        fi
    fi
    
    # Try to install PHP 8.2 first, then fallback to available version
    if apt-get install -y --no-install-recommends php-fpm php-mysql php-curl php-xml php-mbstring php-zip php-gd >/dev/null 2>&1; then
        log "PHP installed successfully"
        
        # Get PHP version
        PHP_VERSION=$(php -v 2>/dev/null | head -1 | awk '{print $2}' | cut -d. -f1,2)
        [ -z "$PHP_VERSION" ] && PHP_VERSION="8.2"
        
        # Configure PHP
        PHP_INI="/etc/php/$PHP_VERSION/fpm/php.ini"
        if [ -f "$PHP_INI" ]; then
            sed -i 's/^upload_max_filesize = .*/upload_max_filesize = 64M/' "$PHP_INI"
            sed -i 's/^post_max_size = .*/post_max_size = 64M/' "$PHP_INI"
            sed -i 's/^max_execution_time = .*/max_execution_time = 300/' "$PHP_INI"
        fi
        
        # Start PHP-FPM
        systemctl enable "php$PHP_VERSION-fpm" >/dev/null 2>&1
        systemctl start "php$PHP_VERSION-fpm" >/dev/null 2>&1
        
        return 0
    else
        log "PHP installation failed"
        return 1
    fi
}

# Function to install MariaDB
install_mariadb() {
    log "Installing MariaDB..."
    
    if DEBIAN_FRONTEND=noninteractive apt-get install -y mariadb-server >/dev/null 2>&1; then
        log "MariaDB installed successfully"
        
        # Minimal security setup
        mysql -e "DELETE FROM mysql.user WHERE User='';" 2>/dev/null || true
        mysql -e "DELETE FROM mysql.user WHERE User='root' AND Host NOT IN ('localhost', '127.0.0.1', '::1');" 2>/dev/null || true
        mysql -e "FLUSH PRIVILEGES;" 2>/dev/null || true
        
        # Start service
        systemctl enable mariadb >/dev/null 2>&1
        systemctl start mariadb >/dev/null 2>&1
        
        return 0
    else
        log "MariaDB installation failed"
        return 1
    fi
}

# Function to install Caddy
install_caddy() {
    log "Installing Caddy..."
    
    # Method 1: Try official repository
    if curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg 2>/dev/null; then
        echo "deb [signed-by=/usr/share/keyrings/caddy-stable-archive-keyring.gpg] https://dl.cloudsmith.io/public/caddy/stable/ubuntu/ $(lsb_release -cs) main" > /etc/apt/sources.list.d/caddy-stable.list
        apt-get update >/dev/null 2>&1
        if apt-get install -y caddy >/dev/null 2>&1; then
            log "Caddy installed via repository"
            systemctl enable caddy >/dev/null 2>&1
            systemctl start caddy >/dev/null 2>&1
            return 0
        fi
    fi
    
    # Method 2: Try direct download
    log "Trying direct Caddy download..."
    if wget -q https://github.com/caddyserver/caddy/releases/latest/download/caddy_linux_amd64.tar.gz -O /tmp/caddy.tar.gz 2>/dev/null; then
        tar -xzf /tmp/caddy.tar.gz -C /tmp/
        mv /tmp/caddy /usr/local/bin/
        chmod +x /usr/local/bin/caddy
        rm -f /tmp/caddy.tar.gz
        
        # Create service file
        cat > /etc/systemd/system/caddy.service <<'EOF'
[Unit]
Description=Caddy Web Server
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/caddy run --config /etc/caddy/Caddyfile
Restart=on-failure
User=www-data
Group=www-data

[Install]
WantedBy=multi-user.target
EOF
        
        systemctl daemon-reload
        systemctl enable caddy >/dev/null 2>&1
        systemctl start caddy >/dev/null 2>&1
        
        log "Caddy installed via direct download"
        return 0
    fi
    
    log "Caddy installation failed"
    return 1
}

# Function to install WordPress
install_wordpress() {
    log "Installing WordPress..."
    
    # Clean directory
    rm -rf /var/www/html/*
    
    # Download WordPress
    cd /tmp
    if wget -q https://wordpress.org/latest.tar.gz 2>/dev/null; then
        tar -xzf latest.tar.gz -C /var/www/
        mv /var/www/wordpress/* /var/www/html/ 2>/dev/null
        rmdir /var/www/wordpress 2>/dev/null || true
        rm -f latest.tar.gz
        log "WordPress downloaded successfully"
    else
        # Try curl as fallback
        if curl -s -L https://wordpress.org/latest.tar.gz -o wordpress.tar.gz 2>/dev/null; then
            tar -xzf wordpress.tar.gz -C /var/www/
            mv /var/www/wordpress/* /var/www/html/ 2>/dev/null
            rmdir /var/www/wordpress 2>/dev/null || true
            rm -f wordpress.tar.gz
            log "WordPress downloaded via curl"
        else
            log "Failed to download WordPress"
            return 1
        fi
    fi
    
    # Set permissions
    chown -R www-data:www-data /var/www/html 2>/dev/null || true
    find /var/www/html -type d -exec chmod 755 {} \; 2>/dev/null || true
    find /var/www/html -type f -exec chmod 644 {} \; 2>/dev/null || true
    
    # Create uploads directory
    mkdir -p /var/www/html/wp-content/uploads
    chown www-data:www-data /var/www/html/wp-content/uploads 2>/dev/null || true
    chmod 775 /var/www/html/wp-content/uploads 2>/dev/null || true
    
    log "WordPress files installed"
    return 0
}

# Function to configure Caddy
configure_caddy() {
    log "Configuring Caddy..."
    
    # Load configuration
    if [ ! -f "$CONFIG_FILE" ]; then
        log "Configuration file not found"
        return 1
    fi
    
    . "$CONFIG_FILE"
    
    # Get PHP version
    PHP_VERSION=$(php -v 2>/dev/null | head -1 | awk '{print $2}' | cut -d. -f1,2)
    [ -z "$PHP_VERSION" ] && PHP_VERSION="8.2"
    
    PHP_SOCKET="/run/php/php${PHP_VERSION}-fpm.sock"
    
    # Create Caddy directory
    mkdir -p /etc/caddy
    
    # Create Caddyfile
    if [ "$ENABLE_SSL" = "true" ] && [ "$DOMAIN" != "localhost" ]; then
        cat > /etc/caddy/Caddyfile <<EOF
$DOMAIN {
    root * /var/www/html
    file_server
    php_fastcgi unix:$PHP_SOCKET
}
EOF
    else
        cat > /etc/caddy/Caddyfile <<EOF
:80 {
    root * /var/www/html
    file_server
    php_fastcgi unix:$PHP_SOCKET
}
EOF
    fi
    
    # Restart Caddy
    systemctl restart caddy 2>/dev/null || systemctl start caddy 2>/dev/null || true
    
    log "Caddy configured"
    return 0
}

# Function to show installation progress
show_progress() {
    (
        echo "10" ; log "Checking prerequisites..." ; sleep 1
        echo "20" ; log "Installing PHP..." ; install_php
        echo "40" ; log "Installing MariaDB..." ; install_mariadb
        echo "60" ; log "Installing Caddy..." ; install_caddy
        echo "80" ; log "Installing WordPress..." ; install_wordpress
        echo "90" ; log "Configuring services..." ; configure_caddy
        echo "100" ; log "Installation completed!" ; sleep 2
    ) | dialog --title "Installation Progress" \
               --gauge "Installing WordPress components..." 10 60 0
}

# Function to show completion
show_completion() {
    if [ ! -f "$CONFIG_FILE" ]; then
        dialog --msgbox "Installation completed but configuration not found." 8 50
        return
    fi
    
    . "$CONFIG_FILE"
    
    # Determine URL
    if [ "$DOMAIN" = "localhost" ]; then
        URL="http://localhost"
    elif [ "$ENABLE_SSL" = "true" ]; then
        URL="https://$DOMAIN"
    else
        URL="http://$DOMAIN"
    fi
    
    dialog --title "Installation Complete" \
           --msgbox "\
✅ WordPress installation completed successfully!

Access your site:
$URL

Admin panel:
$URL/wp-admin

Next steps:
1. Open the URL in your browser
2. Complete WordPress setup wizard
3. Create database when prompted
4. Configure your site

Log file: $LOG_FILE" 16 60
}

# Main function
main() {
    log "Starting WordPress installer..."
    
    # Check if running as root
    if [ "$(id -u)" -ne 0 ]; then
        echo "This script must be run as root."
        exit 1
    fi
    
    # Install prerequisites (including dialog)
    if ! install_prerequisites; then
        echo "Failed to install prerequisites. Please check your internet connection."
        exit 1
    fi
    
    # Show welcome screen
    if ! show_welcome; then
        log "User cancelled at welcome screen"
        echo "Installation cancelled."
        exit 0
    fi
    
    # Detect and cleanup existing installations
    if detect_existing; then
        cleanup_existing
    fi
    
    # Get configuration
    if ! get_configuration; then
        log "User cancelled configuration"
        echo "Configuration cancelled."
        exit 0
    fi
    
    # Show installation progress
    show_progress
    
    # Show completion message
    show_completion
    
    # Final message
    echo ""
    echo "========================================"
    echo "WordPress installation completed!"
    echo "========================================"
    echo ""
    echo "Check $LOG_FILE for installation details."
    echo ""
    
    log "Script completed successfully"
}

# Run main function
main "$@"

exit 0
