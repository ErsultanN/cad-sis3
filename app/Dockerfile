FROM public.ecr.aws/nginx/nginx:stable-alpine
ARG GIT_SHA=dev
COPY index.html /usr/share/nginx/html/index.html
RUN echo "<p>build: ${GIT_SHA}</p>" >> /usr/share/nginx/html/index.html
