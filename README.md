# TP27 — Test de charge et observabilité

Ce TP met en évidence la concurrence entre plusieurs instances d’une API de bibliothèque. Trois instances de `book-service` partagent une base MySQL. Un verrou pessimiste sur la ligne du livre protège le stock pendant l’emprunt. Les appels vers `pricing-service` utilisent Resilience4j (Retry, CircuitBreaker et fallback), et Actuator expose les métriques.

## Architecture

| Composant | Port hôte | Rôle |
| --- | ---: | --- |
| MySQL 8.4 | 3306 | Stock persistant partagé |
| pricing-service | 8082 | Renvoie le prix d’un livre ; peut être mis en panne pour l’exercice |
| book-service-1 | 8081 | API Book, instance 1 |
| book-service-2 | 8083 | API Book, instance 2 |
| book-service-3 | 8084 | API Book, instance 3 |

## Prérequis

- Docker Desktop et Docker Compose
- Java 17 et Maven 3.8+ pour lancer les modules hors Docker
- PowerShell 5.1+ (script Windows) ou Bash et `curl` (script Unix)

## Démarrer l’environnement

À la racine du projet, créer le fichier local de mots de passe puis le modifier :

```powershell
Copy-Item .env.example .env
```

Définir deux mots de passe locaux dans `.env` (`MYSQL_PASSWORD` et `MYSQL_ROOT_PASSWORD`), puis lancer :

```powershell
docker compose up -d --build
docker compose ps
```

Attendre que MySQL, Pricing et les trois instances Book soient `healthy`. Les secrets restent dans `.env`, ignoré par Git.

## Vérification simple

Vérifier les quatre services :

```powershell
8082, 8081, 8083, 8084 | ForEach-Object { Invoke-RestMethod "http://localhost:$_/actuator/health" }
```

Créer un livre avec dix exemplaires :

```powershell
$book = Invoke-RestMethod -Method Post -Uri http://localhost:8081/api/books -ContentType 'application/json' -Body '{"title":"TP-Concurrency","author":"Demo","stock":10}'
$book
$bookId = $book.id
```

Le même livre doit être visible par les trois instances :

```powershell
8081, 8083, 8084 | ForEach-Object { Invoke-RestMethod "http://localhost:$_/api/books" }
```

Faire un emprunt simple :

```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8081/api/books/$bookId/borrow"
```

La réponse contient `stockLeft` décrémenté et `price` supérieur à zéro lorsque Pricing fonctionne.

## Test de charge concurrent

Le script PowerShell envoie 50 demandes en parallèle, réparties entre les ports 8081, 8083 et 8084 :

```powershell
.\scripts\loadtest.ps1 -BookId $bookId -Requests 50
```

Équivalent Bash :

```bash
bash scripts/loadtest.sh "$BOOK_ID" 50
```

Avec un stock initial de 10, le résultat attendu est d’environ 10 réponses HTTP 200, 40 réponses HTTP 409 et aucune autre erreur. Les réponses 409 signifient que le stock est épuisé. Relire `GET /api/books` sur n’importe quelle instance : le stock doit être exactement zéro, jamais négatif. Le dépôt contient des scripts et les commandes de validation ; les nombres ci-dessus sont des attentes du scénario, pas un résultat de mesure enregistré.

## Panne Pricing, fallback et métriques

Arrêter Pricing :

```powershell
docker compose stop pricing-service
```

Créer un second livre avec un stock de dix, récupérer son identifiant puis lancer 30 emprunts :

```powershell
$fallbackBook = Invoke-RestMethod -Method Post -Uri http://localhost:8081/api/books -ContentType 'application/json' -Body '{"title":"TP-Fallback","author":"Demo","stock":10}'
.\scripts\loadtest.ps1 -BookId $fallbackBook.id -Requests 30
```

Environ dix emprunts doivent réussir et inclure `price: 0.0` (fallback) ; le reste doit être en conflit de stock. Redémarrer Pricing :

```powershell
docker compose start pricing-service
```

Lire les métriques exposées par Actuator :

```powershell
$metrics = Invoke-RestMethod http://localhost:8081/actuator/metrics
$metrics.names | Select-String -Pattern 'resilience'
Invoke-RestMethod http://localhost:8081/actuator/metrics/resilience4j.retry.calls
Invoke-RestMethod http://localhost:8081/actuator/metrics/resilience4j.circuitbreaker.calls
```

Les noms peuvent varier selon la version de Resilience4j et les appels qui ont déjà eu lieu. Les logs du circuit breaker sont visibles avec `docker compose logs -f book-service-1`.

## Pourquoi le verrou est nécessaire

`BookRepository.findByIdForUpdate()` applique un verrou `PESSIMISTIC_WRITE` dans la transaction de l’emprunt. Les trois instances utilisent la même base : le verrou MySQL sérialise les débits du livre même si les requêtes arrivent sur des conteneurs différents. La validation du stock et son décrément restent dans la même transaction.

Le Retry répète certains appels transitoirement en échec. Le CircuitBreaker limite les appels vers une dépendance durablement indisponible. Le fallback permet à l’emprunt de continuer avec un prix de secours de `0.0` quand Pricing est hors service.

## Arrêt et données

```powershell
docker compose down
```

Le volume MySQL est conservé. Pour effacer les données locales du TP : `docker compose down -v`.
