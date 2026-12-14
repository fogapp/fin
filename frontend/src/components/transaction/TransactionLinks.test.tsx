import { describe, it, expect, beforeEach, vi } from "vitest";
import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider, useQuery } from "@tanstack/react-query";

vi.mock("@/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/api/client")>("@/api/client");
  return {
    ...actual,
    api: { get: vi.fn(), post: vi.fn(), patch: vi.fn(), delete: vi.fn() },
  };
});

import { api } from "@/api/client";
import { TransactionLinks } from "./TransactionLinks";
import type { CashTransaction, TransactionLink } from "@/api/types";

const apiMock = vi.mocked(api);

const RECEIPT: TransactionLink = {
  id: "l1",
  app: "stamp",
  kind: "message",
  external_id: "msg-81",
  label: "Receipt from Lincoln Elementary",
  url: "https://stamp.home.example/messages/msg-81",
  source_app: "clerk",
  created_at: "2026-11-12T17:02:11Z",
};

const ENTRY: TransactionLink = {
  id: "l2",
  app: "hub",
  kind: "entry",
  external_id: "e-4",
  label: "School fees, autumn term",
  url: "https://hub.home.example/businesses/7/entries/4",
  source_app: "clerk",
  created_at: "2026-11-12T17:02:12Z",
};

function tx(links: TransactionLink[] | undefined): CashTransaction {
  return {
    id: "tx1",
    source: "bank",
    transaction_date: "2026-11-12",
    description: "LINCOLN ELEMENTARY",
    amount: -245,
    transaction_type: "Debit",
    tags: [],
    links,
  } as CashTransaction;
}

/** Renders the chips from the cached row, as the drawer and the detail page
 *  do, so a removal is seen through the cache it edits. */
function Host({ initial }: { initial: CashTransaction }) {
  const { data } = useQuery({ queryKey: ["cash_transactions", initial.id], queryFn: () => initial, initialData: initial, staleTime: Infinity });
  return <TransactionLinks tx={data} />;
}

function renderLinks(initial: CashTransaction) {
  const client = new QueryClient({
    defaultOptions: { queries: { retry: false }, mutations: { retry: false } },
  });
  client.setQueryData(["cash_transactions", {}], [initial, { ...initial, id: "tx2" }]);
  render(
    <QueryClientProvider client={client}>
      <Host initial={initial} />
    </QueryClientProvider>
  );
  return client;
}

beforeEach(() => {
  apiMock.delete.mockReset();
  apiMock.delete.mockResolvedValue(undefined as never);
});

describe("TransactionLinks", () => {
  it("renders nothing for a transaction with no links", () => {
    renderLinks(tx([]));
    expect(screen.queryByText("Links")).not.toBeInTheDocument();
    expect(screen.queryByRole("list")).not.toBeInTheDocument();
  });

  it("renders nothing for a row cached before links existed", () => {
    renderLinks(tx(undefined));
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });

  it("shows each link as a chip with its app and label", () => {
    renderLinks(tx([RECEIPT, ENTRY]));

    expect(screen.getByText("Links")).toBeInTheDocument();
    const chips = screen.getAllByRole("listitem");
    expect(chips).toHaveLength(2);
    expect(within(chips[0]).getByText("stamp")).toBeInTheDocument();
    expect(within(chips[0]).getByText("Receipt from Lincoln Elementary")).toBeInTheDocument();
    expect(within(chips[1]).getByText("hub")).toBeInTheDocument();
    expect(within(chips[1]).getByText("School fees, autumn term")).toBeInTheDocument();
  });

  it("opens the link in a new tab without handing the page its opener or referrer", () => {
    renderLinks(tx([RECEIPT]));

    const link = screen.getByRole("link", { name: /Receipt from Lincoln Elementary/ });
    expect(link).toHaveAttribute("href", "https://stamp.home.example/messages/msg-81");
    expect(link).toHaveAttribute("target", "_blank");
    expect(link).toHaveAttribute("rel", "noopener noreferrer");
    expect(link).toHaveAttribute("title", "Open in stamp: Receipt from Lincoln Elementary");
  });

  it("removes a link through the API and drops its chip, leaving the others", async () => {
    const client = renderLinks(tx([RECEIPT, ENTRY]));

    await userEvent.click(screen.getByRole("button", { name: "Remove link Receipt from Lincoln Elementary" }));

    expect(apiMock.delete).toHaveBeenCalledWith("/cash_transactions/tx1/links/l1");
    await waitFor(() => expect(screen.getAllByRole("listitem")).toHaveLength(1));
    expect(screen.queryByText("Receipt from Lincoln Elementary")).not.toBeInTheDocument();
    expect(screen.getByText("School fees, autumn term")).toBeInTheDocument();

    // The same row in a cached list loses the link too; other rows are untouched.
    const list = client.getQueryData<CashTransaction[]>(["cash_transactions", {}])!;
    expect(list[0].links.map((l) => l.id)).toEqual(["l2"]);
    expect(list[1].links.map((l) => l.id)).toEqual(["l1", "l2"]);
  });

  it("removes the section with its last link", async () => {
    renderLinks(tx([RECEIPT]));

    await userEvent.click(screen.getByRole("button", { name: "Remove link Receipt from Lincoln Elementary" }));

    await waitFor(() => expect(screen.queryByText("Links")).not.toBeInTheDocument());
  });

  it("keeps the chip when the server refuses", async () => {
    apiMock.delete.mockRejectedValue(new Error("This token can only read Fin, not change it."));
    renderLinks(tx([RECEIPT]));

    await userEvent.click(screen.getByRole("button", { name: "Remove link Receipt from Lincoln Elementary" }));

    await waitFor(() => expect(apiMock.delete).toHaveBeenCalled());
    expect(screen.getByText("Receipt from Lincoln Elementary")).toBeInTheDocument();
  });

  it("can drop its heading", () => {
    const client = new QueryClient();
    render(
      <QueryClientProvider client={client}>
        <TransactionLinks tx={tx([RECEIPT])} label={null} />
      </QueryClientProvider>
    );
    expect(screen.queryByText("Links")).not.toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Receipt/ })).toBeInTheDocument();
  });
});
