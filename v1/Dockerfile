FROM nginx:alpine

# Create entrypoint script that generates HTML with hostname at runtime
RUN echo '#!/bin/sh' > /docker-entrypoint.sh && \
    echo 'echo "<html><body><h1>HELLO ASTON V1</h1><p>Pod: $(hostname)</p></body></html>" > /usr/share/nginx/html/index.html' >> /docker-entrypoint.sh && \
    echo 'exec nginx -g "daemon off;"' >> /docker-entrypoint.sh && \
    chmod +x /docker-entrypoint.sh

EXPOSE 80

ENTRYPOINT ["/docker-entrypoint.sh"]