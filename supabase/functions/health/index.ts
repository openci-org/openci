Deno.serve((request) => {
  if (request.method === "GET") {
    return Response.json({ status: "ok" });
  }

  if (request.method === "HEAD") {
    return new Response(null, {
      headers: { "Content-Type": "application/json" },
    });
  }

  return new Response(null, {
    status: 405,
    headers: { Allow: "GET, HEAD" },
  });
});
