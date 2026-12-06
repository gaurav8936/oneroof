# roof-relay: one static Go binary on distroless (no shell, no package manager, runs as nonroot 65532).
#   docker build -t roof-relay relay/      (context = this folder)
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ARG COMMIT=dev
RUN CGO_ENABLED=0 go test ./... && \
    CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o /out/roof-relay ./cmd/roof-relay

FROM gcr.io/distroless/static-debian12:nonroot
ARG COMMIT=dev
ENV RELAY_COMMIT=$COMMIT RELAY_ADDR=:8080
COPY --from=build /out/roof-relay /roof-relay
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/roof-relay"]
