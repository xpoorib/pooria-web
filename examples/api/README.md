# REST API example

    API_KEY=choose-a-long-random-key pooria-web dev

    TOKEN=$(curl -s localhost:8000/api/token -H 'Content-Type: application/json' \
      -d '{"key":"choose-a-long-random-key"}' | sed 's/.*"token":"\([^"]*\)".*/\1/')
    curl localhost:8000/api/books -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/json' -d '{"title":"Shahnameh","author":"Ferdowsi","pages":990}'
    curl localhost:8000/api/books

Tests: `pooria-web test`.
