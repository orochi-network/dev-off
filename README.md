# dev-off

Easy develove &lt;3 Orochi Network

## Check SSH signatures for all commits in a given PR

You can set `BASE_REVISION` environment variable to specify a version of the given script

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/check-ssh.sh | bash
```

## Docker template

Docker template help our CI/CD alway up to date

### Requirement

All repo must include `./scripts/build-prod.sh`, this will be used to build for building images.

### Node.js Application

- `-t | --template`: Template to use, now we support `node`, `next`, `nginx` and `strapi`
  - `node`: Using for Node.js application
  - `next`: Using for Next.js application
  - `nginx`: Using for React.js application or static website
  - `strapi`: Using for Strapi headless CMS (glibc runner `orochinetwork/almalinux:node`, EXPOSE 1337)
- `-f | --file`: Selected file to copy
- `-c | --command`: Command to be executed, default to `["npm", "start"]`

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/dockerfile.sh | bash -- -t node -f package.json -f node_modules -f build -c "[\"yarn\", \"start\"]"
```

### Static website

Build result **MUST** be in `./build`

```bash
curl -sL https://raw.githubusercontent.com/orochi-network/dev-off/main/dockerfile.sh | bash -- -t nginx
```
