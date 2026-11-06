import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { Select } from "./Select";

const options = [{ value: "one", label: "Apple" }, { value: "off", label: "Apricot", disabled: true }, { value: "two", label: "Banana" }, { value: "three", label: "Blueberry" }];

describe("Select", () => {
  it("keeps exploration separate from selection, skips disabled options and restores focus", async () => {
    const user = userEvent.setup(); const change = vi.fn();
    render(<Select locale="en" label="Fruit" options={options} defaultValue="one" onValueChange={change} />);
    const trigger = screen.getByRole("combobox", { name: "Fruit" });
    await user.tab(); await user.keyboard("{ArrowDown}{ArrowDown}");
    expect(trigger).toHaveFocus(); expect(change).not.toHaveBeenCalled();
    expect(trigger).toHaveAttribute("aria-activedescendant", screen.getByRole("option", { name: "Banana" }).id);
    await user.keyboard("{Enter}"); expect(change).toHaveBeenCalledWith("two");
    expect(trigger).toHaveFocus(); expect(trigger).toHaveAttribute("aria-expanded", "false");
    expect(document.querySelector("select")).toBeNull();
  });
  it("Escape cancels, Home/End navigate, and Tab commits while moving to the next control", async () => {
    const user = userEvent.setup(); const change = vi.fn();
    render(<><Select locale="en" label="Fruit" options={options} defaultValue="one" onValueChange={change} /><button>Next</button></>);
    await user.tab(); await user.keyboard("{End}{Escape}"); expect(change).not.toHaveBeenCalled();
    await user.keyboard("{End}{Home}{End}{Tab}"); expect(change).toHaveBeenCalledWith("three");
    expect(screen.getByRole("button", { name: "Next" })).toHaveFocus();
  });
  it("supports prefix search and repeated character cycling", async () => {
    const user = userEvent.setup();
    render(<Select locale="en" label="Fruit" options={options} defaultValue="one" />);
    await user.tab(); await user.keyboard("b");
    const trigger = screen.getByRole("combobox");
    expect(trigger).toHaveAttribute("aria-activedescendant", screen.getByRole("option", { name: "Banana" }).id);
    await user.keyboard("b"); expect(trigger).toHaveAttribute("aria-activedescendant", screen.getByRole("option", { name: "Blueberry" }).id);
  });
  it("submits and resets actual values, including an empty string, and respects fieldsets", async () => {
    const user = userEvent.setup();
    render(<form aria-label="Settings"><Select locale="en" label="Fruit" name="fruit" options={[{ value: "", label: "None" }, ...options]} defaultValue="" /><button type="reset">Reset</button></form>);
    const form = screen.getByRole("form") as HTMLFormElement;
    expect(new FormData(form).get("fruit")).toBe("");
    await user.click(screen.getByRole("combobox")); await user.click(screen.getByRole("option", { name: "Banana" }));
    expect(new FormData(form).get("fruit")).toBe("two");
    await user.click(screen.getByRole("button", { name: "Reset" })); expect(new FormData(form).get("fruit")).toBe("");
    const { container } = render(<form><fieldset disabled><Select locale="en" label="Disabled" name="disabled" options={options} /></fieldset></form>);
    await user.click(screen.getByRole("combobox", { name: "Disabled" })); expect(screen.queryByRole("listbox")).not.toBeInTheDocument();
    expect(new FormData(container.querySelector("form")!).has("disabled")).toBe(false);
  });
  it("exposes empty/error/help states without a fake option", async () => {
    const user = userEvent.setup();
    render(<><p id="help">Choose an available entry</p><Select locale="en" label="Empty" options={[]} aria-invalid="true" aria-describedby="help" /></>);
    const trigger = screen.getByRole("combobox"); expect(trigger).toHaveAccessibleDescription("Choose an available entry");
    expect(trigger).toHaveAttribute("aria-invalid", "true"); await user.click(trigger);
    expect(screen.getByRole("status")).toHaveTextContent("No options available"); expect(screen.queryAllByRole("option")).toHaveLength(0);
  });
  it("cancels on outside pointer interaction and does not choose a disabled option", () => {
    const change = vi.fn(); render(<><Select locale="en" label="Fruit" options={options} onValueChange={change} /><button>Outside</button></>);
    fireEvent.click(screen.getByRole("combobox")); fireEvent.click(screen.getByRole("option", { name: "Apricot" })); expect(change).not.toHaveBeenCalled();
    fireEvent.pointerDown(screen.getByRole("button", { name: "Outside" })); expect(screen.queryByRole("listbox")).not.toBeInTheDocument();
  });
  it("closes when an ancestor fieldset becomes disabled", async () => {
    const user = userEvent.setup();
    const { container } = render(<fieldset><Select locale="en" label="Fruit" options={options} /></fieldset>);
    await user.click(screen.getByRole("combobox"));
    container.querySelector("fieldset")!.disabled = true;
    await waitFor(() => expect(screen.queryByRole("listbox")).not.toBeInTheDocument());
  });
  it("adopts asynchronously available uncontrolled defaults without emitting a change", () => {
    const change = vi.fn(); const { rerender } = render(<Select locale="en" label="Fruit" options={[]} onValueChange={change} />);
    rerender(<Select locale="en" label="Fruit" options={options} onValueChange={change} />);
    expect(screen.getByRole("combobox")).toHaveTextContent("Apple"); expect(change).not.toHaveBeenCalled();
  });
});
