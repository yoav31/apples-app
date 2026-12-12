const express = require("express");
const { MongoClient } = require("mongodb");
const os = require("os");

// Settings come from environment variables (set in docker-compose.yml)
const PORT = process.env.PORT || 3000;
const MONGO_URL = process.env.MONGO_URL || "mongodb://localhost:27017";
const DB_NAME = process.env.DB_NAME || "fruitsdb";

const app = express();
const client = new MongoClient(MONGO_URL);

// Main page: read the apples document from MongoDB and show its qty
app.get("/", async (req, res) => {
  try {
    const apples = await client
      .db(DB_NAME)
      .collection("fruits")
      .findOne({ name: "apples" });

    const qty = apples ? apples.qty : 0;

    res.send(`<!DOCTYPE html>
<html>
  <head><meta charset="utf-8"><title>Hello Apples</title></head>
  <body style="font-family: sans-serif; text-align: center; margin-top: 15vh;">
    <h1>Hello World! &#127822;</h1>
    <p style="font-size: 1.5rem;">There are <b id="apples">${qty}</b> apples in the database.</p>
    <p style="color: gray;">Served by container: ${os.hostname()}</p>
  </body>
</html>`);
  } catch (err) {
    console.error("DB query failed:", err.message);
    res.status(500).send("Database error");
  }
});

// Health check, used by the Docker health check, the HAProxy health check and the tests
app.get("/health", (req, res) => res.send("OK"));

// Connect to MongoDB first (retry until it is ready), then start the server
async function start() {
  for (let attempt = 1; attempt <= 10; attempt++) {
    try {
      await client.connect();
      console.log("Connected to MongoDB");
      app.listen(PORT, () => console.log(`App listening on port ${PORT}`));
      return;
    } catch (err) {
      console.log(`MongoDB not ready (attempt ${attempt}/10), retrying in 3s...`);
      await new Promise((r) => setTimeout(r, 3000));
    }
  }
  console.error("Could not connect to MongoDB, exiting");
  process.exit(1);
}

start();
