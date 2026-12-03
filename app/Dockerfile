FROM golang:1.25-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY main.go .
RUN CGO_ENABLED=0 go build -trimpath -o /demo .
FROM scratch
COPY --from=build /demo /demo
USER 65532:65532
ENTRYPOINT ["/demo"]
