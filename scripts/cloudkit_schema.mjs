// Loads cloudkit/schema.ckdb into the iCloud container's Development environment and tells
// whether the live (Production) environment has it yet. Run by the "iCloud schema" workflow.
//
// Needs: CLOUDKIT_MANAGEMENT_TOKEN (CloudKit Console > Settings > Tokens), TEAM_ID.
// Production can only be changed in CloudKit Console ("Deploy Schema Changes"), by design.
import database from "@apple/cktool.database";
import target from "@apple/cktool.target.nodejs";
import fs from "fs/promises";

const { CKEnvironment, PromisesApi } = database;
const { File, createConfiguration } = target;

const CONTAINER = "iCloud.com.neolyth.runtrack";
const token = process.env.CLOUDKIT_MANAGEMENT_TOKEN;
const teamId = process.env.TEAM_ID;
if (!token) {
  console.log("::error::The CLOUDKIT_MANAGEMENT_TOKEN secret is missing. See the iCloud steps in README.md.");
  process.exit(1);
}
if (!teamId) {
  console.log("::error::No team ID.");
  process.exit(1);
}

const api = new PromisesApi({
  configuration: createConfiguration(),
  security: { ManagementTokenAuth: token },
});

function explain(error) {
  const parts = [error?.message];
  if (error?.statusCode) parts.push(`HTTP ${error.statusCode}`);
  if (error?.result) {
    try { parts.push(JSON.stringify(error.result)); } catch { parts.push(String(error.result)); }
  }
  return parts.filter(Boolean).join(" ") || String(error);
}

const text = await fs.readFile(new URL("../cloudkit/schema.ckdb", import.meta.url));
const types = [...text.toString().matchAll(/RECORD TYPE (\w+)/g)].map((m) => m[1]).filter((t) => t !== "Users");
const file = () => new File([text], "schema.ckdb");
const where = { teamId, containerId: CONTAINER, environment: CKEnvironment.DEVELOPMENT };

try {
  await api.validateSchema({ ...where, file: file() });
  console.log("Schema is valid.");
  await api.importSchema({ ...where, file: file() });
  console.log(`Loaded the schema into ${CONTAINER} (Development).`);
} catch (error) {
  console.log(`::error::CloudKit refused the schema: ${explain(error)}`);
  console.log("If it says the container is unknown, check step 1 of the iCloud setup (the container name must be exactly " + CONTAINER + ").");
  process.exit(1);
}

try {
  const live = await api.exportSchema({ teamId, containerId: CONTAINER, environment: CKEnvironment.PRODUCTION });
  const blob = live?.result;
  const liveText = blob && typeof blob.text === "function" ? await blob.text() : String(blob ?? "");
  const missing = types.filter((t) => !new RegExp(`RECORD TYPE\\s+"?${t}"?\\b`).test(liveText));
  if (missing.length === 0 && liveText.includes("RECORD TYPE")) {
    console.log("Production has every record type. Following and sharing are ready.");
  } else {
    console.log(`::warning::Production does not have ${missing.join(", ") || "the schema"} yet. Open CloudKit Console > ${CONTAINER} > Deploy Schema Changes, and deploy.`);
  }
} catch (error) {
  console.log(`Could not read the Production schema (${explain(error)}). Deploy it in CloudKit Console > Deploy Schema Changes.`);
}
